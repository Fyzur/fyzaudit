@echo off
rem Double-click to open the tool in its own window.
rem -ExecutionPolicy Bypass applies to this one run only. It changes no setting on the PC.
setlocal
title FyzAudit
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "PS=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
"%PS%" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0FyzAudit.ps1" %*
if errorlevel 1 pause
