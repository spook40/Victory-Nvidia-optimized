@echo off
setlocal
set "PSH=powershell"
where pwsh >nul 2>nul && set "PSH=pwsh"
set "SCRIPT=%~dp0scripts\play-nv.ps1"
if not exist "%SCRIPT%" (
  echo Missing launcher script: %SCRIPT%
  exit /b 1
)
if /i "%~1"=="check" (
  %PSH% -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%" -Check
  exit /b %ERRORLEVEL%
)
if /i "%~1"=="preload" (
  %PSH% -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%" -FirstTime
  exit /b %ERRORLEVEL%
)
%PSH% -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%" %*
set "CODE=%ERRORLEVEL%"
if not "%CODE%"=="0" (
  echo.
  echo Launch exited with code %CODE%.
  pause
)
exit /b %CODE%
