@echo off
setlocal EnableExtensions DisableDelayedExpansion
title BiliMusic Widget - local APK signing
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0Sign-BiliMusic.ps1"
set "status=%ERRORLEVEL%"
echo.
if not "%status%"=="0" echo Signing did not finish. Keep the installed app and its data.
pause
exit /b %status%
