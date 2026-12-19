@echo off
REM EXECUCAO: apaga os temporarios (pede para digitar SIM antes).
REM Pede permissao de administrador e roda o script de manutencao.
net session >nul 2>&1
if %errorlevel% neq 0 (
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Manutencao-PC.ps1" -Executar
echo.
pause
