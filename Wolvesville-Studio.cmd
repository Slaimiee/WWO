@echo off
setlocal
set "studioOutput=%~dp0Studio\bin\Launcher"

rem Activate an existing Studio instead of rebuilding its executable.
powershell.exe -NoProfile -Command "$studio = Get-Process -Name WolvesvilleStudio -ErrorAction SilentlyContinue | Select-Object -First 1; if ($null -eq $studio) { exit 0 }; if ($studio.MainWindowHandle -ne 0) { try { Add-Type -AssemblyName Microsoft.VisualBasic; [Microsoft.VisualBasic.Interaction]::AppActivate($studio.Id) } catch {} }; exit 10"
if errorlevel 10 (
    echo Wolvesville Studio dang mo. Dong phien hien tai roi mo lai file nay de chay ban moi.
    pause
    exit /b 0
)

dotnet build "%~dp0Studio\WolvesvilleStudio.csproj" --nologo --output "%studioOutput%"
if errorlevel 1 (
    pause
    exit /b 1
)
start "" "%studioOutput%\WolvesvilleStudio.exe"
