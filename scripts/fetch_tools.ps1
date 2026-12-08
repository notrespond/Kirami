# Fetch bundled Windows runtime tools (aria2c.exe / ffmpeg.exe) and compile
# installer\folder_picker.exe from installer\folder_picker.cpp.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File scripts\fetch_tools.ps1
#   powershell -ExecutionPolicy Bypass -File scripts\fetch_tools.ps1 -SkipExisting
#   powershell -ExecutionPolicy Bypass -File scripts\fetch_tools.ps1 -FolderPickerOnly
#
# This script is deliberately ASCII-only for Windows PowerShell 5.1.

param(
    [switch]$SkipExisting,
    [switch]$FolderPickerOnly,
    [string]$Aria2Url = "https://github.com/aria2/aria2/releases/download/release-1.37.0/aria2-1.37.0-win-64bit-build1.zip",
    [string]$FfmpegUrl = "https://github.com/GyanD/codexffmpeg/releases/download/9.1/ffmpeg-9.1-essentials_build.zip"
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$root = Split-Path -Parent $PSScriptRoot
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("kirami-tools-" + [Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force -Path $tempRoot | Out-Null

function Invoke-DownloadFile([string[]]$Urls, [string]$OutFile) {
    $lastError = $null
    foreach ($url in $Urls) {
        if ([string]::IsNullOrWhiteSpace($url)) { continue }
        Write-Host "Downloading: $url" -ForegroundColor Cyan
        & curl.exe --fail --location --show-error --retry 3 --retry-delay 3 --retry-all-errors --connect-timeout 20 --max-time 300 --output $OutFile $url
        if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $OutFile)) {
            return
        }
        $lastError = "Download failed ($LASTEXITCODE): $url"
        Write-Warning $lastError
        if (Test-Path -LiteralPath $OutFile) {
            Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue
        }
    }
    throw $lastError
}

function Build-FolderPicker {
    $cppPath = Join-Path $root "installer\folder_picker.cpp"
    $exePath = Join-Path $root "installer\folder_picker.exe"
    if (-not (Test-Path -LiteralPath $cppPath)) {
        throw "Missing source: $cppPath"
    }
    if ($SkipExisting -and (Test-Path -LiteralPath $exePath)) {
        Write-Host "folder_picker.exe already exists, skipping compile." -ForegroundColor Yellow
        return
    }

    $vswhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
    if (-not (Test-Path -LiteralPath $vswhere)) {
        throw "vswhere.exe not found. Install Visual Studio 2022 C++ Desktop tools."
    }
    $vsPath = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath | Select-Object -First 1
    if (-not $vsPath) {
        throw "Visual Studio C++ x64 build tools were not found."
    }
    $vcvars = Join-Path $vsPath "VC\Auxiliary\Build\vcvars64.bat"
    if (-not (Test-Path -LiteralPath $vcvars)) {
        throw "vcvars64.bat not found: $vcvars"
    }

    $objPath = Join-Path $tempRoot "folder_picker.obj"
    $cmd = "call `"$vcvars`" >nul && cl /nologo /utf-8 /O2 /EHsc /DUNICODE /D_UNICODE /Fo:`"$objPath`" /Fe:`"$exePath`" `"$cppPath`" kernel32.lib user32.lib ole32.lib shell32.lib /link /SUBSYSTEM:WINDOWS"
    Write-Host "Compiling installer\folder_picker.exe..." -ForegroundColor Cyan
    & cmd.exe /c $cmd
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $exePath)) {
        throw "Failed to compile installer\folder_picker.exe (exit=$LASTEXITCODE)"
    }
    Write-Host "Ready: $exePath" -ForegroundColor Green
}

try {
    Build-FolderPicker
    if ($FolderPickerOnly) {
        return
    }

    $aria2Dir = Join-Path $root "windows\third_party\aria2"
    $aria2Exe = Join-Path $aria2Dir "aria2c.exe"
    New-Item -ItemType Directory -Force -Path $aria2Dir | Out-Null
    if (-not ($SkipExisting -and (Test-Path -LiteralPath $aria2Exe))) {
        $aria2Zip = Join-Path $tempRoot "aria2.zip"
        $aria2Unpack = Join-Path $tempRoot "aria2"
        Invoke-DownloadFile @($Aria2Url) $aria2Zip
        Expand-Archive -LiteralPath $aria2Zip -DestinationPath $aria2Unpack -Force
        $foundAria2 = Get-ChildItem -LiteralPath $aria2Unpack -Recurse -Filter "aria2c.exe" | Select-Object -First 1
        if (-not $foundAria2) { throw "aria2c.exe was not found in archive." }
        Copy-Item -LiteralPath $foundAria2.FullName -Destination $aria2Exe -Force
        Write-Host "Ready: $aria2Exe" -ForegroundColor Green
    } else {
        Write-Host "aria2c.exe already exists, skipping download." -ForegroundColor Yellow
    }

    $ffmpegDir = Join-Path $root "windows\third_party\ffmpeg"
    $ffmpegExe = Join-Path $ffmpegDir "ffmpeg.exe"
    New-Item -ItemType Directory -Force -Path $ffmpegDir | Out-Null
    if (-not ($SkipExisting -and (Test-Path -LiteralPath $ffmpegExe))) {
        $ffmpegZip = Join-Path $tempRoot "ffmpeg.zip"
        $ffmpegUnpack = Join-Path $tempRoot "ffmpeg"
        $ffmpegUrls = @(
            $FfmpegUrl,
            "https://github.com/BtbN/FFmpeg-Builds/releases/download/latest/ffmpeg-master-latest-win64-gpl.zip",
            "https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-essentials.zip"
        )
        Invoke-DownloadFile $ffmpegUrls $ffmpegZip
        Expand-Archive -LiteralPath $ffmpegZip -DestinationPath $ffmpegUnpack -Force
        $foundFfmpeg = Get-ChildItem -LiteralPath $ffmpegUnpack -Recurse -Filter "ffmpeg.exe" | Select-Object -First 1
        if (-not $foundFfmpeg) { throw "ffmpeg.exe was not found in archive." }
        Copy-Item -LiteralPath $foundFfmpeg.FullName -Destination $ffmpegExe -Force
        Write-Host "Ready: $ffmpegExe" -ForegroundColor Green
    } else {
        Write-Host "ffmpeg.exe already exists, skipping download." -ForegroundColor Yellow
    }
} finally {
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
