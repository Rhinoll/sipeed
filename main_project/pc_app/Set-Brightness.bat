@echo off
rem Sets the screen brightness once and exits, e.g.:  Set-Brightness.bat 90
rem Useful to restore brightness after auto-brightness was stopped (works for DDC/CI monitors too).
if "%~1"=="" (
  set /p PCT=Brightness, percent 0-100: 
) else (
  set PCT=%~1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0AutoBrightness.ps1" -SetBrightness %PCT%
if errorlevel 1 pause
