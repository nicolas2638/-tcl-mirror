@echo off
setlocal
powershell.exe -NoProfile -NonInteractive -File "%~dp0CaptureNico.ps1"
if errorlevel 1 pause
endlocal
