# Runs all FPGA simulations (Icarus Verilog):
#   meter : light_meter_top with sensor (5 lux values, unplug/replug) and without sensor
#   probe : sensor_probe_top, 4 wiring scenarios
# LCD frames are decoded from the SPI pins and saved to main_project\sim_out\*.png,
# UART lines of the meter run are saved to sim_out\uart_log.txt (input for the PC app test).
param(
    [ValidateSet('all', 'meter', 'probe')][string]$Target = 'all',
    [string]$IcarusBin = 'C:\Users\Admin\AppData\Local\Temp\opencode\iverilog\bin'
)
$ErrorActionPreference = 'Stop'
$compiler = Join-Path $IcarusBin 'iverilog.exe'
$runtime = Join-Path $IcarusBin 'vvp.exe'
if (!(Test-Path -LiteralPath $compiler)) { throw 'Icarus Verilog not found. Specify -IcarusBin <folder with iverilog.exe>.' }

$root   = Split-Path $PSScriptRoot -Parent
$srcDir = Join-Path $root 'src'
$outDir = Join-Path $root 'sim_out'
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

function Convert-PpmToPng([string]$ppm, [int]$scale = 3) {
    Add-Type -AssemblyName System.Drawing
    $t = ([System.IO.File]::ReadAllText($ppm)) -split '\s+' | Where-Object { $_ -ne '' }
    $w = [int]$t[1]; $h = [int]$t[2]
    $bmp = New-Object System.Drawing.Bitmap ($w * $scale), ($h * $scale)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $k = 4
    for ($y = 0; $y -lt $h; $y++) {
        for ($x = 0; $x -lt $w; $x++) {
            $c = [System.Drawing.Color]::FromArgb([int]$t[$k], [int]$t[$k + 1], [int]$t[$k + 2]); $k += 3
            $b = New-Object System.Drawing.SolidBrush $c
            $g.FillRectangle($b, $x * $scale, $y * $scale, $scale, $scale)
            $b.Dispose()
        }
    }
    $g.Dispose()
    $png = [System.IO.Path]::ChangeExtension($ppm, '.png')
    $bmp.Save($png, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    Remove-Item -LiteralPath $ppm
    $png
}

function Invoke-Sim([string]$name, [string]$top, [string[]]$sources, [string[]]$defines) {
    Write-Host "=== $name ==="
    $defArgs = @(); foreach ($d in $defines) { $defArgs += @('-D', $d) }
    & $compiler -g2012 -Wall @defArgs -s $top -o simulation.vvp @sources 2>&1 | ForEach-Object { Write-Host $_ }
    if ($LASTEXITCODE -ne 0) { throw "Compilation failed ($name)." }
    $out = & $runtime -n simulation.vvp
    $out | ForEach-Object { Write-Host $_ }
    return [bool]($out -match '^PASS')
}

$failed = @()
Push-Location $srcDir
try {
    if ($Target -in 'all', 'meter') {
        $meter = 'meter_top.v', 'bh1750_reader.v', 'i2c_master.v', 'bin_to_bcd.v', 'lux_uart.v', 'uart_tx.v',
                 'lux_pixels.v', 'lcd_st7789.v', 'spi_byte_tx.v', 'bh1750_model.v', 'tb_meter.v'
        $ok = Invoke-Sim 'meter: no sensor' 'tb_meter' $meter @('NO_SENSOR')
        if (-not $ok) { $failed += 'meter: no sensor' }
        # Run the connected scenario last so sim_out\uart_log.txt holds its lines
        $ok = Invoke-Sim 'meter: sensor connected' 'tb_meter' $meter @()
        if (-not $ok) { $failed += 'meter: sensor connected' }
        Get-ChildItem -LiteralPath $outDir -Filter *.ppm | ForEach-Object { 'PNG: ' + (Convert-PpmToPng $_.FullName) }
    }
    if ($Target -in 'all', 'probe') {
        $probe = 'probe_top.v', 'bh1750_probe.v', 'i2c_master.v', 'probe_reporter.v', 'bin_to_bcd.v', 'uart_tx.v',
                 'bh1750_model.v', 'tb_probe.v'
        foreach ($scen in 'SCEN_NORMAL', 'SCEN_SWAP', 'SCEN_NODEV', 'SCEN_FLOAT') {
            $ok = Invoke-Sim "probe: $scen" 'tb_probe' $probe @($scen)
            if (-not $ok) { $failed += "probe: $scen" }
        }
    }
} finally {
    Remove-Item -LiteralPath (Join-Path $srcDir 'simulation.vvp') -ErrorAction SilentlyContinue
    Pop-Location
}
if ($failed.Count) { throw "Failed: $($failed -join ', ')" }
'All simulations passed.'
