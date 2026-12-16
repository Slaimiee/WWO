[CmdletBinding()]
param(
    [string]$OutputDirectory = (Join-Path $PSScriptRoot '../artifacts/portable'),
    [string]$AutoHotkeyZip,
    [string]$AutoHotkeySourceZip
)

$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$version = '2.0.34'
$digest = 'A7E5459AFF855ADB13A82243921C3D19AC773F2B531CE0BCB0EEACD82E20EE41'
$scratchRoot = [IO.Directory]::CreateDirectory((Join-Path $repo 'Studio/bin/PortableBuild')).FullName
$scratch = [IO.Directory]::CreateDirectory((Join-Path $scratchRoot ([guid]::NewGuid().ToString('N')))).FullName

try {
    if (!$AutoHotkeyZip) {
        $AutoHotkeyZip = Join-Path $scratch "AutoHotkey_$version.zip"
        $binaryUrl = "https://github.com/AutoHotkey/AutoHotkey/releases/download/v$version/AutoHotkey_$version.zip"
        Invoke-WebRequest -UseBasicParsing -TimeoutSec 60 -Uri $binaryUrl -OutFile $AutoHotkeyZip
    }
    if ((Get-FileHash -LiteralPath $AutoHotkeyZip -Algorithm SHA256).Hash -ne $digest) {
        throw "SHA-256 verification failed for AutoHotkey v$version."
    }
    if (!$AutoHotkeySourceZip) {
        $AutoHotkeySourceZip = Join-Path $scratch "AutoHotkey-$version-source.zip"
        $sourceUrl = "https://api.github.com/repos/AutoHotkey/AutoHotkey/zipball/v$version"
        Invoke-WebRequest -UseBasicParsing -TimeoutSec 60 -Uri $sourceUrl -OutFile $AutoHotkeySourceZip
    }

    $vendor = Join-Path $scratch 'vendor'
    Expand-Archive -LiteralPath $AutoHotkeyZip -DestinationPath $vendor
    $bundle = Join-Path $scratch 'bundle'
    $runtime = [IO.Directory]::CreateDirectory((Join-Path $bundle 'Runtime')).FullName
    $legacy = [IO.Directory]::CreateDirectory((Join-Path $runtime 'Legacy')).FullName
    $licenses = [IO.Directory]::CreateDirectory((Join-Path $runtime 'ThirdParty')).FullName
    Get-ChildItem -LiteralPath (Join-Path $repo 'Runtime') -Filter '*.ahk' -File | Copy-Item -Destination $runtime
    Copy-Item -LiteralPath (Join-Path $repo 'Runtime/Legacy/IniMigration.ahk') -Destination $legacy
    Copy-Item -LiteralPath (Join-Path $vendor 'AutoHotkey64.exe') -Destination $runtime
    Copy-Item -LiteralPath (Join-Path $vendor 'license.txt') -Destination (Join-Path $licenses 'AutoHotkey-GPL-2.0.txt')
    Copy-Item -LiteralPath $AutoHotkeySourceZip -Destination (Join-Path $licenses "AutoHotkey-$version-source.zip")

    $archive = Join-Path $scratch 'Runtime.zip'
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::CreateFromDirectory($bundle, $archive)
    $published = Join-Path $scratch 'publish'
    $publishArguments = @(
        'publish', (Join-Path $repo 'Studio/WolvesvilleStudio.csproj'),
        '--nologo', '-c', 'Release', '-r', 'win-x64', '--self-contained', 'true',
        '-p:PublishSingleFile=true', '-p:IncludeNativeLibrariesForSelfExtract=true',
        '-p:DebugType=None', '-p:DebugSymbols=false', "-p:PortableRuntimeArchive=$archive",
        '-o', $published
    )
    & dotnet @publishArguments
    if ($LASTEXITCODE -ne 0) { throw "dotnet publish failed (exit code $LASTEXITCODE)." }
    $output = [IO.Directory]::CreateDirectory([IO.Path]::GetFullPath($OutputDirectory)).FullName
    Copy-Item -LiteralPath (Join-Path $published 'WolvesvilleStudio.exe') -Destination $output
    Get-Item -LiteralPath (Join-Path $output 'WolvesvilleStudio.exe') | Select-Object FullName, Length
}
finally {
    $directory = Get-Item -LiteralPath $scratch -ErrorAction SilentlyContinue
    if ($directory -and !$directory.LinkType -and $directory.Parent.FullName -eq $scratchRoot) {
        Remove-Item -LiteralPath $directory.FullName -Recurse -Force
    }
}
