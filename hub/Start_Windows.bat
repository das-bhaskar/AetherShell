@echo off
rem Starts AetherShell on Windows. The work is done by launcher\launch.ps1.
title AetherShell Hub
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0launcher\launch.ps1" %*
set "AETHERSHELL_RC=%errorlevel%"
if not "%AETHERSHELL_RC%"=="0" (
    echo.
    echo AetherShell stopped. The message above says why.
    pause
)
exit /b %AETHERSHELL_RC%
