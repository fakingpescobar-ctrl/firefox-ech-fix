@echo off
setlocal
chcp 65001 >nul
echo === Firefox ===
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0fix.ps1"
echo.
echo === Chromium (Yandex / Chrome / Edge / ...) ===
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0chromium-fix.ps1"
echo.
pause
