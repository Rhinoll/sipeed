param(
    [int]$Location = 4625,
    [string]$GowinRoot = 'C:\Gowin\Gowin_V1.9.12.04_x64'
)
$ErrorActionPreference = 'Stop'
$programmer = Join-Path $GowinRoot 'Programmer\bin\programmer_cli.exe'
$srcDir = Join-Path (Split-Path $PSScriptRoot -Parent) 'src'
$bitstream = Join-Path $srcDir 'impl\pnr\button_lcd.fs'
if (!(Test-Path -LiteralPath $programmer)) { throw "Programmer not found: $programmer" }
if (!(Test-Path -LiteralPath $bitstream)) { throw 'Build first: run build.ps1.' }

# Operation 5 = embFlash Erase,Program
Push-Location (Split-Path -Parent $programmer)
try {
    & $programmer --device GW1NR-9C --operation_index 5 --cable-index 4 --location $Location --frequency 2.5MHz --fsFile $bitstream
    if ($LASTEXITCODE -ne 0) { throw "Programmer exited with code $LASTEXITCODE." }
} finally {
    Pop-Location
}
