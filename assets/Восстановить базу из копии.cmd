@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0restore-backup.ps1"
echo.
pause
