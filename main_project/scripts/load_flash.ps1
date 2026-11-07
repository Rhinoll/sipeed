# Writes the light meter into the FPGA's embedded Flash: it then starts on every power-up
# (any USB port / charger). After this the laptop only needs the PC app, not GOWIN.
#   .\load_flash.ps1                -> light meter
#   .\load_flash.ps1 -Target probe  -> wiring probe (normally not needed)
param(
    [ValidateSet('meter', 'probe')][string]$Target = 'meter',
    [int]$Location = 4625,
    [string]$GowinRoot = 'C:\Gowin\Gowin_V1.9.12.04_x64'
)
$ErrorActionPreference = 'Stop'
$programmer = Join-Path $GowinRoot 'Programmer\bin\programmer_cli.exe'
$name = @{ meter = 'light_meter'; probe = 'sensor_probe' }[$Target]
$bitstream = Join-Path (Split-Path $PSScriptRoot -Parent) "src\impl_$Target\pnr\$name.fs"
if (!(Test-Path -LiteralPath $programmer)) { throw "Programmer not found: $programmer" }
if (!(Test-Path -LiteralPath $bitstream)) { throw "Build first: .\build.ps1 -Target $Target" }

# Operation 5 = embFlash Erase,Program (verified with test_project)
Push-Location (Split-Path -Parent $programmer)
try {
    & $programmer --device GW1NR-9C --operation_index 5 --cable-index 4 --location $Location --frequency 2.5MHz --fsFile $bitstream
    if ($LASTEXITCODE -ne 0) { throw "Programmer exited with code $LASTEXITCODE." }
} finally {
    Pop-Location
}
