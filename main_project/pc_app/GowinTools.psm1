# GowinTools.psm1 - load a bitstream into the Tang Nano 9K with GOWIN programmer_cli.exe.
# Used by pc_app (automatic SRAM load) and by main_project\scripts\load_sram.ps1 / load_flash.ps1.
#
# Why auto-detection: the board's USB-JTAG (BL702) shows up as two cables, both named
# "USB Debugger A", that differ only by USB location (on the dev PC: 4625 = JTAG, 4626 = UART
# side; scanning the wrong one HANGS). The numbers change with the PC / USB port, so every
# location is probed with a timeout, lowest first, and the hung process is killed.

Set-StrictMode -Version 2.0

# ---------------------------------------------------------------------------
# Programmer discovery
# ---------------------------------------------------------------------------
function Find-GowinProgrammer {
    param([string]$Hint = 'auto')
    $candidates = @()
    if ($Hint -and $Hint -ne 'auto') {
        # Accept the exe itself, a ...\Programmer\bin folder or a GOWIN root folder
        $candidates += $Hint
        $candidates += (Join-Path $Hint 'programmer_cli.exe')
        $candidates += (Join-Path $Hint 'Programmer\bin\programmer_cli.exe')
    }
    if ($env:GOWIN_PROGRAMMER) { $candidates += $env:GOWIN_PROGRAMMER }
    foreach ($root in 'C:\Gowin', "$env:ProgramFiles\Gowin", "${env:ProgramFiles(x86)}\Gowin", 'D:\Gowin') {
        if ($root -and (Test-Path -LiteralPath $root)) {
            # Newest install first (folder names contain the version)
            Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue |
                Sort-Object Name -Descending |
                ForEach-Object { $candidates += (Join-Path $_.FullName 'Programmer\bin\programmer_cli.exe') }
        }
    }
    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { return (Resolve-Path -LiteralPath $c).Path }
    }
    return $null
}

# ---------------------------------------------------------------------------
# Run programmer_cli with a timeout (a scan on the wrong USB interface never returns)
# ---------------------------------------------------------------------------
function Invoke-ProgrammerCli {
    param([string]$Programmer, [string[]]$Arguments, [int]$TimeoutSec = 15)
    $out = [System.IO.Path]::GetTempFileName()
    $err = [System.IO.Path]::GetTempFileName()
    try {
        # Windows PowerShell 5.1 Start-Process does not quote arguments: do it for paths with spaces
        $argLine = ($Arguments | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
        # programmer_cli must run from its own folder (it loads DLLs/configs relative to it)
        $p = Start-Process -FilePath $Programmer -ArgumentList $argLine -WorkingDirectory (Split-Path -Parent $Programmer) `
                           -NoNewWindow -PassThru -RedirectStandardOutput $out -RedirectStandardError $err
        $finished = $p.WaitForExit($TimeoutSec * 1000)
        if (-not $finished) { try { $p.Kill() } catch { } }
        $text = (Get-Content -LiteralPath $out -Raw -ErrorAction SilentlyContinue) + (Get-Content -LiteralPath $err -Raw -ErrorAction SilentlyContinue)
        [pscustomobject]@{ TimedOut = (-not $finished); ExitCode = $(if ($finished) { $p.ExitCode } else { $null }); Output = [string]$text }
    } finally {
        Remove-Item -LiteralPath $out, $err -ErrorAction SilentlyContinue
    }
}

# Parses "Cable found:  USB Debugger A/0/4625/null (USB location:4625)" lines -> sorted locations
function ConvertFrom-CableScan {
    param([string]$Text)
    $locs = foreach ($m in [regex]::Matches([string]$Text, 'USB location:\s*(\d+)')) { [int]$m.Groups[1].Value }
    @($locs | Sort-Object -Unique)
}

function Find-JtagLocation {
    param([string]$Programmer, [int]$TimeoutSec = 10)
    $scan = Invoke-ProgrammerCli -Programmer $Programmer -Arguments @('--scan-cables', 'F') -TimeoutSec 15
    foreach ($loc in (ConvertFrom-CableScan $scan.Output)) {
        $r = Invoke-ProgrammerCli -Programmer $Programmer -TimeoutSec $TimeoutSec `
                 -Arguments @('--scan', '--cable-index', '4', '--location', "$loc", '--frequency', '2.5MHz')
        if (-not $r.TimedOut -and $r.Output -match '([1-9]\d*) device\(s\) found') { return $loc }
    }
    return $null
}

# ---------------------------------------------------------------------------
# Load a bitstream. Target 'sram' = until power-off (operation 2), 'flash' = embedded Flash (operation 5)
# ---------------------------------------------------------------------------
function Invoke-BitstreamLoad {
    param(
        [Parameter(Mandatory)][string]$Bitstream,
        [ValidateSet('sram', 'flash')][string]$Target = 'sram',
        [string]$Programmer = 'auto',
        [int]$Location = 0          # 0 = auto-detect
    )
    if (-not (Test-Path -LiteralPath $Bitstream)) { throw "Bitstream not found: $Bitstream" }
    $exe = Find-GowinProgrammer $Programmer
    if (-not $exe) { throw 'GOWIN programmer_cli.exe not found (install GOWIN Programmer or pass -Programmer <path>).' }
    if ($Location -le 0) {
        $Location = Find-JtagLocation -Programmer $exe
        if (-not $Location) { throw 'Board not found on JTAG (is it connected? close other Programmer windows and replug USB).' }
    }
    $op = @{ sram = '2'; flash = '5' }[$Target]
    $r = Invoke-ProgrammerCli -Programmer $exe -TimeoutSec 180 -Arguments @(
        '--device', 'GW1NR-9C', '--operation_index', $op, '--cable-index', '4', '--location', "$Location",
        '--frequency', '2.5MHz', '--fsFile', (Resolve-Path -LiteralPath $Bitstream).Path)
    $ok = (-not $r.TimedOut) -and ($r.Output -match 'Finished')
    # Keep only the meaningful lines (the progress bar is one huge line)
    $summary = ($r.Output -split "`r?`n" | Where-Object { $_ -match 'Target|User Code|Status Code|Finished|Error|error|Cost' } |
                ForEach-Object { $_.Trim() }) -join "`n"
    [pscustomobject]@{ Success = $ok; Location = $Location; Programmer = $exe; Summary = $summary }
}

Export-ModuleMember -Function Find-GowinProgrammer, Invoke-ProgrammerCli, ConvertFrom-CableScan, Find-JtagLocation, Invoke-BitstreamLoad
