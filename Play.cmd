@echo off
setlocal
set "PSH=powershell"
where pwsh >nul 2>nul && set "PSH=pwsh"
set "SCRIPT=%~dp0scripts\play-nv.ps1"
if not exist "%SCRIPT%" (
  echo Missing launcher script: %SCRIPT%
  exit /b 1
)
if /i "%~1"=="help" goto :help
if /i "%~1"=="-h" goto :help
if /i "%~1"=="--help" goto :help
if "%~1"=="/?" goto :help
if /i "%~1"=="check" (
  shift
  goto :check
)
if /i "%~1"=="preload" (
  shift
  goto :preload
)
goto :run

:help
%PSH% -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%" -Help
exit /b %ERRORLEVEL%

:check
%PSH% -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%" -Check %1 %2 %3 %4 %5 %6 %7 %8 %9
exit /b %ERRORLEVEL%

:preload
%PSH% -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%" -FirstTime %1 %2 %3 %4 %5 %6 %7 %8 %9
exit /b %ERRORLEVEL%

:run
%PSH% -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%" %*
set "CODE=%ERRORLEVEL%"
if not "%CODE%"=="0" (
  echo.
  echo Launch exited with code %CODE%.
  pause
)
exit /b %CODE%
