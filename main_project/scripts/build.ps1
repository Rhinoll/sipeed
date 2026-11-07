# Builds a bitstream with GOWIN EDA.
#   .\build.ps1                -> light meter  (src\impl_meter\pnr\light_meter.fs)
#   .\build.ps1 -Target probe  -> wiring probe (src\impl_probe\pnr\sensor_probe.fs)
param(
    [ValidateSet('meter', 'probe')][string]$Target = 'meter',
    [string]$GowinRoot = 'C:\Gowin\Gowin_V1.9.12.04_x64'
)
$ErrorActionPreference = 'Stop'
$shell = Join-Path $GowinRoot 'IDE\bin\gw_sh.exe'
if (!(Test-Path -LiteralPath $shell)) { throw "GOWIN not found: $shell" }

$srcDir = Join-Path (Split-Path $PSScriptRoot -Parent) 'src'
$tclScript = Join-Path $PSScriptRoot "build_$Target.tcl"
$name = @{ meter = 'light_meter'; probe = 'sensor_probe' }[$Target]

# GOWIN always writes to src\impl; keep each target's results in its own folder.
$impl = Join-Path $srcDir 'impl'
$targetImpl = Join-Path $srcDir "impl_$Target"
if (Test-Path -LiteralPath $impl) { Remove-Item -Recurse -Force -LiteralPath $impl }

$started = Get-Date
$process = Start-Process -FilePath $shell -ArgumentList $tclScript -WorkingDirectory $srcDir -NoNewWindow -Wait -PassThru
if ($process.ExitCode -ne 0) { throw "GOWIN exited with code $($process.ExitCode)." }

$bitstream = Join-Path $impl "pnr\$name.fs"
if (!(Test-Path -LiteralPath $bitstream)) { throw 'No bitstream generated. Inspect GOWIN reports.' }
if ((Get-Item -LiteralPath $bitstream).LastWriteTime -lt $started) { throw 'Bitstream was not updated by this build.' }

if (Test-Path -LiteralPath $targetImpl) { Remove-Item -Recurse -Force -LiteralPath $targetImpl }
Move-Item -LiteralPath $impl -Destination $targetImpl

$fmax = Select-String -LiteralPath (Join-Path $targetImpl "pnr\$name.tr") -Pattern 'sys_clk\s+27\.000\(MHz\)\s+([\d.]+)\(MHz\)' |
        ForEach-Object { $_.Matches[0].Groups[1].Value } | Select-Object -First 1
"Bitstream: $(Join-Path $targetImpl "pnr\$name.fs")"
"Fmax: $fmax MHz (required 27 MHz)"
if ($fmax -and [double]$fmax -lt 27) { throw 'Timing FAILED: Fmax below 27 MHz.' }
