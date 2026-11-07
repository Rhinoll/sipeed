@echo off
rem Removes auto-brightness from Windows startup and stops the background instance.
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "$l = [Environment]::GetFolderPath('Startup') + '\Sipeed AutoBrightness.lnk';" ^
  "if (Test-Path $l) { Remove-Item $l; Write-Host 'Autostart removed.' } else { Write-Host 'Autostart was not installed.' }"
call "%~dp0Stop-AutoBrightness.bat" nopause
pause
