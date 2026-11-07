@echo off
rem Adds auto-brightness to Windows startup (runs hidden, log: %LOCALAPPDATA%\SipeedAutoBrightness.log)
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "$s = (New-Object -ComObject WScript.Shell).CreateShortcut([Environment]::GetFolderPath('Startup') + '\Sipeed AutoBrightness.lnk');" ^
  "$s.TargetPath = 'powershell.exe';" ^
  "$s.Arguments = '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File \"%~dp0AutoBrightness.ps1\" -Quiet -LogFile \"' + $env:LOCALAPPDATA + '\SipeedAutoBrightness.log\"';" ^
  "$s.WorkingDirectory = '%~dp0';" ^
  "$s.WindowStyle = 7;" ^
  "$s.Save();" ^
  "Write-Host 'Autostart installed:' $s.FullName"
echo Starting it now in the background...
start "" /min powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0AutoBrightness.ps1" -Quiet -LogFile "%LOCALAPPDATA%\SipeedAutoBrightness.log"
pause
