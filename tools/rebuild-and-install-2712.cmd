@echo off
setlocal
call "%~dp0rebuild-and-install.cmd"
exit /b %ERRORLEVEL%
