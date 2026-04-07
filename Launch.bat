@echo off
:: ============================================================
::  LAPTOP REFURBISH TOOLKIT — Launcher
::  Double-click this file to start the toolkit.
::  The PowerShell script will request admin rights automatically.
:: ============================================================
cd /d "%~dp0"
PowerShell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Toolkit.ps1"
if %ERRORLEVEL% NEQ 0 (
    echo.
    echo  ERROR: Could not launch Toolkit.ps1
    echo  Make sure PowerShell 5.1 or higher is installed.
    echo.
    pause
)
