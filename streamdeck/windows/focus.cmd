@echo off
rem Brings a window to the front by part of its title. Usage: focus.cmd "Claude"
if "%~1"=="" exit /b 1
powershell -NoProfile -WindowStyle Hidden -Command "(New-Object -ComObject WScript.Shell).AppActivate('%~1') | Out-Null"
