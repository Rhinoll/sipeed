@echo off
rem Auto-brightness from the Tang Nano 9K light sensor. Double-click to start.
rem Extra arguments are passed through, e.g.:  Start-AutoBrightness.bat -DryRun
title Auto-brightness (Tang Nano 9K)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0AutoBrightness.ps1" %*
if errorlevel 1 pause
