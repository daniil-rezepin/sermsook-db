@echo off
rem Gets the clinic records back from the backup (runbook A). Only with the dentist's yes.
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "tools\restore-database.ps1"
echo.
pause
