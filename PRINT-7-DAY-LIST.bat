@echo off
rem Opens the list of the next 7 days of appointments (made every night). Press Ctrl+P to print.
cd /d "%~dp0"
if exist "offline\next_7_days.html" (start "" "offline\next_7_days.html") else (echo No list yet: it is made by the nightly backup at 19:45. & pause)
