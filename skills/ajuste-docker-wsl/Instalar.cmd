@echo off
if not exist "%~dp0scripts\Instalar.ps1" (
  echo Extraia o zip inteiro para uma pasta antes de instalar.
  pause
  exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Instalar.ps1" %*
pause
