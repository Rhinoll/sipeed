param([string]$IcarusBin = 'C:\Users\Admin\AppData\Local\Temp\opencode\iverilog\bin')
$ErrorActionPreference = 'Stop'
$compiler = Join-Path $IcarusBin 'iverilog.exe'
$runtime = Join-Path $IcarusBin 'vvp.exe'
if (!(Test-Path -LiteralPath $compiler)) { throw 'Specify -IcarusBin with the Icarus Verilog bin folder.' }

$srcDir = Join-Path (Split-Path $PSScriptRoot -Parent) 'src'
Push-Location $srcDir
try {
    & $compiler -g2012 -Wall -s tb_button_lcd -o simulation.vvp button_counter.v spi_byte_tx.v counter_pixels.v lcd_st7789.v uart_tx.v uart_logger.v tb_button_lcd.v
    if ($LASTEXITCODE -ne 0) { throw 'Simulation compilation failed.' }
    & $runtime simulation.vvp
    if ($LASTEXITCODE -ne 0) { throw 'Simulation failed.' }
} finally { Pop-Location }
