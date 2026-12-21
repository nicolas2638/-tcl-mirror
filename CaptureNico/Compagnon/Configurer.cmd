@echo off
setlocal
powershell.exe -NoProfile -File "%~dp0CaptureNico.ps1" -Configurer
if errorlevel 1 echo Configuration non terminee.
pause
endlocal
