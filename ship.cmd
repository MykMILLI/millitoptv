@echo off
setlocal
rem Builds and ships Android, Windows and the web app in one go. See tools\ship.ps1.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\ship.ps1" %*
exit /b %ERRORLEVEL%
