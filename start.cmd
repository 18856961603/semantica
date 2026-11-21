@echo off
rem Double-click to start semantica (brings up LDAP too).
rem   start.cmd -Build    rebuild the explorer image (after code changes)
rem   start.cmd -Status   show container status only
rem   start.cmd -Down     stop the stack (data volumes kept)
setlocal
where pwsh >nul 2>nul
if %errorlevel% neq 0 goto useps
pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0start.ps1" %*
goto done
:useps
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0start.ps1" %*
:done
if errorlevel 1 (
  echo.
  echo Failed. Press any key to exit...
  pause >nul
)
