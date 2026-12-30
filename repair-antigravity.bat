@echo off
setlocal
cd /d "%~dp0"
chcp 65001 >nul

echo.
echo Repairing Antigravity login...
echo Start Clash / proxy first. Port is auto-detected (7890, 7897, ...).
echo.

set "EXTRA="
if not "%PROXY_URL%"=="" set "EXTRA=-ProxyUrl %PROXY_URL%"

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0repair-antigravity.ps1" %EXTRA% %*
set "ERR=%ERRORLEVEL%"

echo.
if not "%ERR%"=="0" (
  echo Repair failed with exit code %ERR%.
  pause
  exit /b %ERR%
)

echo Press any key to close...
pause >nul
exit /b 0
