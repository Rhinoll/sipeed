# Loads a bitstream into FPGA SRAM: runs until power-off, the Flash content is NOT touched
# (after replugging the board starts the design stored in Flash again).
#   .\load_sram.ps1                   -> light meter
#   .\load_sram.ps1 -Target probe     -> wiring probe
#   .\load_sram.ps1 -Location 4625    -> skip JTAG auto-detection
# The programmer and the JTAG USB location are found automatically (see pc_app\GowinTools.psm1).
param(
    [ValidateSet('meter', 'probe')][string]$Target = 'meter',
    [int]$Location = 0,                 # 0 = auto-detect
    [string]$Programmer = 'auto'        # programmer_cli.exe, its folder or a GOWIN root folder
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $root 'pc_app\GowinTools.psm1') -Force

$name = @{ meter = 'light_meter'; probe = 'sensor_probe' }[$Target]
$bitstream = Join-Path $root "src\impl_$Target\pnr\$name.fs"
if (!(Test-Path -LiteralPath $bitstream)) { throw "Build first: .\build.ps1 -Target $Target" }

"Loading $name into SRAM..."
$r = Invoke-BitstreamLoad -Bitstream $bitstream -Target sram -Programmer $Programmer -Location $Location
$r.Summary
"Programmer: $($r.Programmer); JTAG USB location: $($r.Location)"
if (-not $r.Success) { throw 'SRAM load failed.' }
'Done.'
