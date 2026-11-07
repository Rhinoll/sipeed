@echo off
rem Stops a running (e.g. hidden, from autostart) auto-brightness instance.
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "$p = Get-CimInstance Win32_Process -Filter \"Name='powershell.exe'\" | Where-Object { $_.CommandLine -like '*AutoBrightness.ps1*' -and $_.ProcessId -ne $PID };" ^
  "if ($p) { $p | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }; Write-Host ('Stopped: ' + @($p).Count) } else { Write-Host 'Auto-brightness is not running.' }"
if not "%1"=="nopause" pause
