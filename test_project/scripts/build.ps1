param([string]$GowinRoot = 'C:\Gowin\Gowin_V1.9.12.04_x64')
$ErrorActionPreference = 'Stop'
$shell = Join-Path $GowinRoot 'IDE\bin\gw_sh.exe'
if (!(Test-Path -LiteralPath $shell)) { throw "GOWIN not found: $shell" }

$srcDir = Join-Path (Split-Path $PSScriptRoot -Parent) 'src'
$tclScript = Join-Path $PSScriptRoot 'build.tcl'

$started = Get-Date
$process = Start-Process -FilePath $shell -ArgumentList $tclScript -WorkingDirectory $srcDir -NoNewWindow -Wait -PassThru
if ($process.ExitCode -ne 0) { throw "GOWIN exited with code $($process.ExitCode)." }

$bitstream = Join-Path $srcDir 'impl\pnr\button_lcd.fs'
if (!(Test-Path -LiteralPath $bitstream)) { throw 'No bitstream generated. Inspect GOWIN reports.' }
if ((Get-Item -LiteralPath $bitstream).LastWriteTime -lt $started) { throw 'Bitstream was not updated by this build.' }
"Bitstream generated successfully: $bitstream"
