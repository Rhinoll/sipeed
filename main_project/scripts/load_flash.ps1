# Writes a bitstream into the FPGA's embedded Flash: it then starts on every power-up.
# !!! This REPLACES whatever is in Flash now (currently: the test_project button counter). !!!
#   .\load_flash.ps1                  -> light meter (asks for confirmation)
#   .\load_flash.ps1 -Force           -> no confirmation
#   .\load_flash.ps1 -Target probe    -> wiring probe (normally not needed)
param(
    [ValidateSet('meter', 'probe')][string]$Target = 'meter',
    [int]$Location = 0,                 # 0 = auto-detect
    [string]$Programmer = 'auto',
    [switch]$Force
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $root 'pc_app\GowinTools.psm1') -Force

$name = @{ meter = 'light_meter'; probe = 'sensor_probe' }[$Target]
$bitstream = Join-Path $root "src\impl_$Target\pnr\$name.fs"
if (!(Test-Path -LiteralPath $bitstream)) { throw "Build first: .\build.ps1 -Target $Target" }

if (-not $Force) {
    $a = Read-Host "Write $name into Flash? The current Flash design will be erased. Type YES to continue"
    if ($a -ne 'YES') { 'Cancelled.'; return }
}
"Writing $name into embedded Flash (takes ~10 s)..."
$r = Invoke-BitstreamLoad -Bitstream $bitstream -Target flash -Programmer $Programmer -Location $Location
$r.Summary
"Programmer: $($r.Programmer); JTAG USB location: $($r.Location)"
if (-not $r.Success) { throw 'Flash write failed.' }
'Done. The design now starts automatically on power-up.'
