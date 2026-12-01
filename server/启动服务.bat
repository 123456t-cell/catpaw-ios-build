@echo off
chcp 65001 >nul
cd /d "%~dp0"
title 影库服务

where node >nul 2>nul
if errorlevel 1 (
	echo.
	echo [x] 没有检测到 Node.js
	echo     请先安装 Node.js 18 或更高版本: https://nodejs.org/zh-cn
	echo.
	pause
	exit /b 1
)

echo.
echo   正在启动片源服务，请不要关闭此窗口...
echo   启动后手机填: http://本机局域网IP:2333/website
echo.

node server.js 2333
echo.
echo   服务已退出。
pause
