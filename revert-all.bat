@echo off
setlocal
chcp 65001 >nul
echo === Firefox ===
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0fix.ps1" -Revert
echo.
echo === Chromium (Yandex / Chrome / Edge / ...) ===
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0chromium-fix.ps1" -Revert
echo.
pause
