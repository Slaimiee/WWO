@echo off
dotnet build "%~dp0Studio\WolvesvilleStudio.csproj" --nologo
if errorlevel 1 (
    pause
    exit /b 1
)
start "" "%~dp0Studio\bin\Debug\net10.0-windows\WolvesvilleStudio.exe"
