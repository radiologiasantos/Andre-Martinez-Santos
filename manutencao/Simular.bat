@echo off
REM SIMULACAO: mostra o que seria limpo, NAO apaga nada.
REM Pede permissao de administrador e roda o script de manutencao.
net session >nul 2>&1
if %errorlevel% neq 0 (
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Manutencao-PC.ps1" 
echo.
pause
