@echo off
chcp 936 >nul 2>&1
setlocal
cd /d "%~dp0"
title ÉèÖÃ 40HX Gen3 µÇÂ¼×ÔÆô£¨P8 ·¨£©
if /i "%~1"=="elevated" shift
net session >nul 2>&1
if errorlevel 1 goto elevate
goto run

:elevate
set "HXSELF=%~f0"
powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList 'elevated' -Verb RunAs"
exit /b 0

:run
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Manage-Gen3P8Task.ps1" -Action install
echo.
if not "%NO_PAUSE%"=="1" pause
