@echo off
REM Duplo clique para rodar. Para mudar o tempo: RODAR_DIAGNOSTICO.bat 20   (minutos)
set MIN=%1
if "%MIN%"=="" set MIN=10
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0diagnostico_tcfc.ps1" -Minutos %MIN%
pause
