@echo off
chcp 936 >nul 2>&1
setlocal
cd /d "%~dp0"
title 40HX Gen3 P8 训练（强制 P8，不拔线、不黑屏）
if /i "%~1"=="elevated" shift
net session >nul 2>&1
if errorlevel 1 goto elevate
goto run

:elevate
echo 正在请求管理员权限（会弹 UAC）...
set "HXSELF=%~f0"
powershell -NoProfile -Command "Start-Process -FilePath $env:HXSELF -ArgumentList 'elevated' -Verb RunAs"
exit /b 0

:run
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Invoke-Gen3P8Train.ps1"
set "RC=%ERRORLEVEL%"
echo.
if "%RC%"=="0" echo [成功] 已训到 PCIe Gen3。空闲时 GPU-Z 显示 1.1 是省电，跑负载或带宽测试会回到 3.0。
if "%RC%"=="7" echo [失败] GPU 没进 P8，未执行训练，请看日志。
if not "%RC%"=="0" if not "%RC%"=="7" echo [失败] 退出码 %RC%，请看日志。
echo 日志: C:\ProgramData\40HXUnlock\gen3_p8_train.log
echo.
if not "%NO_PAUSE%"=="1" pause
exit /b %RC%
