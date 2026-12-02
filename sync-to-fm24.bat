@echo off
setlocal
cd /d "%~dp0"

set "PS_SCRIPT=%~dp0scripts\sync-fm24-lnc.ps1"

if /i "%~1"=="--watch" (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" -Watch
    exit /b %ERRORLEVEL%
)
if /i "%~1"=="--install-startup" (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" -InstallStartup
    exit /b %ERRORLEVEL%
)
if /i "%~1"=="--uninstall-startup" (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" -UninstallStartup
    exit /b %ERRORLEVEL%
)
if /i "%~1"=="--stop" (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" -StopWatcher
    exit /b %ERRORLEVEL%
)
if /i "%~1"=="--status" (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" -Status
    exit /b %ERRORLEVEL%
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" -Once
exit /b %ERRORLEVEL%
