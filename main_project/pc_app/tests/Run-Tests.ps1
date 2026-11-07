# Unit + end-to-end tests for the auto-brightness app. No hardware, no brightness changes.
#   powershell -ExecutionPolicy Bypass -File tests\Run-Tests.ps1
# The end-to-end test replays main_project\sim_out\uart_log.txt, i.e. the UART lines that
# the simulated FPGA (tb_meter) really transmitted, if that file exists.
$ErrorActionPreference = 'Stop'
$app = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $app 'LuxBrightness.psm1') -Force

$script:pass = 0; $script:fail = 0
function Check([string]$name, [bool]$cond, [string]$detail = '') {
    if ($cond) { $script:pass++; Write-Host "  PASS $name" -ForegroundColor Green }
    else { $script:fail++; Write-Host "  FAIL $name $detail" -ForegroundColor Red }
}
function Throws([scriptblock]$sb) { try { & $sb; $false } catch { $true } }

$S = Get-DefaultSettings

Write-Host '--- Protocol parsing'
$r = ConvertFrom-LuxLine 'LUX=00350 STATUS=OK      '
Check 'OK line'                  ($r.Ok -and $r.Lux -eq 350)
$r = ConvertFrom-LuxLine "LUX=54612 STATUS=OK      `r"
Check 'OK line with CR, max lux' ($r.Ok -and $r.Lux -eq 54612)
$r = ConvertFrom-LuxLine 'LUX=----- STATUS=NOSENSOR'
Check 'NOSENSOR line'            ((-not $r.Ok) -and $null -eq $r.Lux -and $r.Status -eq 'NOSENSOR')
$r = ConvertFrom-LuxLine 'LUX=----- STATUS=BUSFAULT'
Check 'BUSFAULT line (wiring fault)'  ((-not $r.Ok) -and $r.Status -eq 'BUSFAULT')
Check 'garbage ignored'          ($null -eq (ConvertFrom-LuxLine '#0007 P31(SCL)=OK ...'))
Check 'truncated line ignored'   ($null -eq (ConvertFrom-LuxLine 'LUX=003'))
Check 'empty / null ignored'     ($null -eq (ConvertFrom-LuxLine '') -and $null -eq (ConvertFrom-LuxLine $null))

Write-Host '--- Lux -> brightness curve'
Check 'curve point 0 lx -> 10%'       ((Get-TargetBrightness 0 $S) -eq 10)
Check 'curve point 200 lx -> 50%'     ((Get-TargetBrightness 200 $S) -eq 50)
Check 'curve point 10000 lx -> 100%'  ((Get-TargetBrightness 10000 $S) -eq 100)
Check 'above curve -> 100%'           ((Get-TargetBrightness 54612 $S) -eq 100)
Check 'interpolated 350 lx -> 59%'    ((Get-TargetBrightness 350 $S) -eq 59) "got $(Get-TargetBrightness 350 $S)"
$prev = -1; $mono = $true
foreach ($lx in 0, 1, 2, 5, 10, 20, 50, 100, 200, 350, 500, 1000, 2000, 3000, 5000, 10000, 30000, 65535) {
    $b = Get-TargetBrightness $lx $S
    if ($b -lt $prev -or $b -lt 10 -or $b -gt 100) { $mono = $false }
    $prev = $b
}
Check 'monotonic and within 10..100%' $mono
$S2 = Get-DefaultSettings; $S2.MinBrightness = 30; $S2.MaxBrightness = 70
Check 'Min/Max clamp' ((Get-TargetBrightness 0 $S2) -eq 30 -and (Get-TargetBrightness 50000 $S2) -eq 70)

Write-Host '--- Controller'
$t0 = Get-Date '2026-01-01T12:00:00'
$c = New-BrightnessController -Settings $S
$v = Step-BrightnessController $c 350 $t0
Check 'first reading with unknown brightness jumps to target' ($v -eq 59)
$v = Step-BrightnessController $c 380 $t0.AddSeconds(1)
Check 'small change (inside hysteresis) ignored' ($null -eq $v)

$c = New-BrightnessController -Settings $S -Current 20
$vals = @(); $t = $t0
for ($i = 0; $i -lt 60; $i++) {
    $t = $t.AddMilliseconds(250)
    $v = Step-BrightnessController $c 2000 $t
    if ($null -ne $v) { $vals += $v }
}
$steps = @(); $p = 20; foreach ($x in $vals) { $steps += [math]::Abs($x - $p); $p = $x }
$maxStep = ($steps | Measure-Object -Maximum).Maximum
Check 'fade reaches target exactly'          ($c.Current -eq (Get-TargetBrightness 2000 $S)) "current $($c.Current)"
Check 'fade steps <= MaxStepPerUpdate'       ($maxStep -le $S.MaxStepPerUpdate) "max step $maxStep"
Check 'fade is monotonic'                    (($vals | Sort-Object) -join ',' -eq ($vals -join ','))

$c = New-BrightnessController -Settings $S -Current 50
$n = 0
foreach ($i in 1..5) { if ($null -ne (Step-BrightnessController $c 300 $t0.AddMilliseconds(10 * $i))) { $n++ } }
Check 'rate limit (MinIntervalMs)' ($n -le 1) "writes: $n"

$c = New-BrightnessController -Settings $S -Current 59
$t = $t0; $max = 59
foreach ($lx in @(350) * 10 + @(50000) + @(350) * 10) {
    $t = $t.AddMilliseconds(250)
    $v = Step-BrightnessController $c $lx $t
    if ($null -ne $v -and $v -gt $max) { $max = $v }
}
Check 'single flash spike ignored (median filter)' ($max -eq 59 -and $c.Current -eq 59) "max $max, now $($c.Current)"

$c = New-BrightnessController -Settings $S -Current 59
$t = $t0
foreach ($lx in @(350) * 4 + @(50000) * 40) { $t = $t.AddMilliseconds(250); [void](Step-BrightnessController $c $lx $t) }
Check 'sustained bright light still reaches 100%' ($c.Current -eq 100) "now $($c.Current)"

Write-Host '--- Settings'
$loaded = Import-Settings (Join-Path $app 'settings.json')
Check 'settings.json loads' ($loaded.Curve.Count -eq 8 -and $loaded.Port -eq 'auto')
$bad = Join-Path $env:TEMP 'lux_bad_settings.json'
'{ "Curve": [[0,10],[0,20]] }' | Set-Content -LiteralPath $bad -Encoding UTF8
Check 'non-increasing curve rejected' (Throws { Import-Settings $bad })
'{ "MinBrightness": 80, "MaxBrightness": 20 }' | Set-Content -LiteralPath $bad -Encoding UTF8
Check 'Min > Max rejected' (Throws { Import-Settings $bad })
Remove-Item -LiteralPath $bad

Write-Host '--- Port discovery (mocked PnP data)'
$mock = @(
    [pscustomobject]@{ Name = 'Communications Port (COM1)'; PNPDeviceID = 'ACPI\PNP0501\1' },
    [pscustomobject]@{ Name = 'USB Serial Device (COM3)';  PNPDeviceID = 'USB\VID_1A86&PID_7523\5&1' },
    [pscustomobject]@{ Name = 'USB Serial Port (COM5)';    PNPDeviceID = 'FTDIBUS\VID_0403+PID_6010+FACTORYAIOT_PROB\0000' }
)
$cand = @(Get-BoardPortCandidates -PnpDevices $mock)
$one = @(Get-BoardPortCandidates -PnpDevices @($mock[2]))
Check 'single port stays a list (no string unrolling)' ($one.Count -eq 1 -and $one[0] -eq 'COM5')
Check 'Tang Nano port ranked first' ($cand[0] -eq 'COM5') ($cand -join ',')
Check 'all ports kept as fallback'  ($cand.Count -eq 3)
Check 'explicit port is respected'  ((Find-LightMeterPort -Preferred 'COM9') -eq 'COM9')

$boards = @(Get-BoardPorts -PnpDevices $mock)
Check 'board port filter (VID_0403 PID_6010 only)' ($boards.Count -eq 1 -and $boards[0] -eq 'COM5')

Write-Host '--- GOWIN programmer helpers (GowinTools.psm1)'
Import-Module (Join-Path $app 'GowinTools.psm1') -Force
$scanText = " Cable found:  USB Debugger A/0/4626/null (USB location:4626)`n Cable found:  USB Debugger A/1/4625/null (USB location:4625)`n Cost 0.04 second(s)"
$locs = ConvertFrom-CableScan $scanText
Check 'cable scan parsed, lowest location first' ($locs.Count -eq 2 -and $locs[0] -eq 4625 -and $locs[1] -eq 4626) ($locs -join ',')
Check 'no cables -> empty list' ((ConvertFrom-CableScan 'Error: no cable').Count -eq 0)
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$r = Invoke-ProgrammerCli -Programmer "$env:SystemRoot\System32\PING.EXE" -Arguments @('-n', '30', '127.0.0.1') -TimeoutSec 2
Check 'hung programmer is killed after timeout' ($r.TimedOut -and $sw.Elapsed.TotalSeconds -lt 8) ("{0:N1}s" -f $sw.Elapsed.TotalSeconds)
$r = Invoke-ProgrammerCli -Programmer "$env:SystemRoot\System32\cmd.exe" -Arguments @('/c', 'echo', 'path with spaces') -TimeoutSec 5
Check 'arguments with spaces are passed quoted' ((-not $r.TimedOut) -and $r.Output -match '"path with spaces"') $r.Output
$fs = Join-Path $app ([string](Get-DefaultSettings).Bitstream)
Check 'default Bitstream path points to the built meter' (Test-Path -LiteralPath $fs) $fs
$prog = Find-GowinProgrammer
Write-Host "       programmer on this PC: $(if ($prog) { $prog } else { 'not installed' })"

Write-Host '--- Backends (no brightness is changed)'
$none = Get-BrightnessBackend 'none'
& $none.Set 42
Check 'dry-run backend records' ($none.Log.Count -eq 1 -and $none.Log[0] -eq 42)
Check 'WMI probe does not throw' (-not (Throws { [void](Test-WmiBrightness) }))
$ddcOk = $true; $ddcInfo = ''
try { Initialize-Ddc; $ddcInfo = ([LuxDdc]::Get() -join ', ') } catch { $ddcOk = $false; $ddcInfo = $_.Exception.Message }
Check 'DDC/CI helper compiles and reads (read-only)' $ddcOk $ddcInfo
Write-Host "       WMI available: $(Test-WmiBrightness); DDC/CI monitors brightness: [$ddcInfo]"

Write-Host '--- End-to-end (AutoBrightness.ps1 in replay mode)'
$tmp = Join-Path $env:TEMP 'lux_replay.txt'
(@('LUX=----- STATUS=NOSENSOR') + @('LUX=00350 STATUS=OK      ') * 40 + @('garbage') + @('LUX=00002 STATUS=OK      ') * 60) |
    Set-Content -LiteralPath $tmp -Encoding ASCII
$sum = & (Join-Path $app 'AutoBrightness.ps1') -ReplayFile $tmp -DryRun -Quiet -PassThru -SettingsPath (Join-Path $app 'settings.json')
Check 'replay: all lines read'        ($sum.Lines -eq 102 -and $sum.Readings -eq 100 -and $sum.Errors -eq 1)
Check 'replay: first value = 59%'     ($sum.Applied[0] -eq 59) ($sum.Applied -join ',')
Check 'replay: settles at dark level (within hysteresis)' ([math]::Abs($sum.Final - (Get-TargetBrightness 2 $S)) -lt $S.Hysteresis) "final $($sum.Final)"
Remove-Item -LiteralPath $tmp

$simLog = Join-Path (Split-Path $app -Parent) 'sim_out\uart_log.txt'
if (Test-Path -LiteralPath $simLog) {
    $sum = & (Join-Path $app 'AutoBrightness.ps1') -ReplayFile $simLog -DryRun -Quiet -PassThru -SettingsPath (Join-Path $app 'settings.json')
    $okRange = @($sum.Applied | Where-Object { $_ -lt 10 -or $_ -gt 100 }).Count -eq 0
    Check 'FPGA sim log: parsed readings and sensor errors' ($sum.Readings -gt 100 -and $sum.Errors -gt 0) "readings $($sum.Readings), errors $($sum.Errors)"
    Check 'FPGA sim log: brightness always 10..100%' $okRange
    Check 'FPGA sim log: rises to >= 95% at 50000 lx' ((@($sum.Applied) | Measure-Object -Maximum).Maximum -ge 95)
    Check 'FPGA sim log: drops to 10% at 0..2 lx' ((@($sum.Applied) | Measure-Object -Minimum).Minimum -eq 10)
    Write-Host ("       sim log: {0} lines, {1} brightness writes: {2}" -f $sum.Lines, $sum.Applied.Count, (($sum.Applied | Select-Object -First 30) -join ' '))
} else {
    Write-Host "  SKIP FPGA sim log (run main_project\scripts\simulate.ps1 -Target meter first)" -ForegroundColor Yellow
}

Write-Host ''
Write-Host "Passed: $script:pass  Failed: $script:fail"
if ($script:fail -gt 0) { exit 1 }
