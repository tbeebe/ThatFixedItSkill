@echo off
rem Runs submit.ps1 without changing the PowerShell execution policy. Same arguments as submit.ps1.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0submit.ps1" %*
exit /b %ERRORLEVEL%
