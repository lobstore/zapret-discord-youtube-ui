@echo off
setlocal
set "UI=%~dp0ui\ZapretUI.ps1"
if not exist "%UI%" (
  echo [ERROR] ui\ZapretUI.ps1 not found.
  pause
  exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%UI%"
