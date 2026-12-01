@echo off
rem headersHelper entry point on Windows: runs mcp-headers.ps1 without changing the PowerShell execution policy.
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0mcp-headers.ps1"
exit /b %ERRORLEVEL%
