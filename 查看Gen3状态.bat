@echo off
chcp 936 >nul 2>&1
setlocal
cd /d "%~dp0"
title �鿴 40HX Gen3 ״̬
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Manage-Gen3P8Task.ps1" -Action status
echo.
if not "%NO_PAUSE%"=="1" pause
