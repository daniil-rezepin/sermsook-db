@echo off
rem Shows in plain words whether last night's backup worked. Changes nothing.
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "tools\check-backup.ps1"
echo.
pause
