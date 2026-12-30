@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0rebuild-and-install.ps1"
exit /b %ERRORLEVEL%
