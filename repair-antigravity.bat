@echo off
setlocal
cd /d "%~dp0"

REM Default Clash / Clash Verge mixed port. Override before running if needed:
REM   set PROXY_URL=http://127.0.0.1:7897
if "%PROXY_URL%"=="" set "PROXY_URL=http://127.0.0.1:7890"

echo.
echo Repairing Antigravity launcher...
echo Proxy: %PROXY_URL%
echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0repair-antigravity.ps1" -ProxyUrl "%PROXY_URL%"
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
