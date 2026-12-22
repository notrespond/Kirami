# Kirami Windows release packaging (binary Kirami.exe).
# Usage:
#   powershell -ExecutionPolicy Bypass -File scripts\build_installer.ps1
#   powershell -ExecutionPolicy Bypass -File scripts\build_installer.ps1 -SkipBuild
#
# Reads version/build from pubspec.yaml, builds the Flutter Windows release,
# compiles installer\kirami.iss with Inno Setup 6, then writes dist\latest.json
# with the real SHA-256 and byte size. Upload dist\Kirami-Setup-*.exe and
# dist\latest.json to the static update directory to publish an update.
#
# This script is deliberately ASCII-only: Windows PowerShell 5.1 reads
# BOM-less UTF-8 scripts using the system ANSI code page.

param(
    [switch]$SkipBuild,
    [string]$DownloadBaseUrl = "https://kirami.otakusdremingworld.xyz/releases",
    [string]$FallbackBaseUrl = "https://github.com/notrespond/kirami-releases/releases/download",
    [ValidateSet("stable", "preview")]
    [string]$Channel = "stable",
    [string]$Highlights = "",
    [string[]]$Added = @(),
    [string[]]$Improved = @(),
    [string[]]$Fixed = @(),
    [string]$ReleaseNotesUrl = "",
    [string]$DistDir = "",
    [switch]$AllowStrippedLibmpv,
    [string[]]$DartDefine = @()
)

$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
$pubspecPath = Join-Path $root "pubspec.yaml"
$releaseDir = Join-Path $root "build\windows\x64\runner\Release"
if ([string]::IsNullOrWhiteSpace($DistDir)) {
    $distDir = Join-Path $root "dist"
} elseif ([IO.Path]::IsPathRooted($DistDir)) {
    $distDir = [IO.Path]::GetFullPath($DistDir)
} else {
    $distDir = [IO.Path]::GetFullPath((Join-Path (Get-Location).Path $DistDir))
}
$issPath = Join-Path $root "installer\kirami.iss"

# Pinned full libmpv 0.42 build (see scripts\prepare_libmpv.ps1) and the
# known stripped 0.36 fallback shipped by media_kit_libs_windows_video.
$expectedLibmpvSha256 = "0cdea144d82472c0fa7b74e6184d30cbea123d2bcad9f4f8dec9bded4fccb62a"
$expectedLibmpvSize = 123267584
$strippedLibmpvSha256 = "d5f0694b08c124e785d858d00082f3e3b158dd9138bfc48c0382bf1eb443a5fc"
$strippedLibmpvSize = 29764622

Write-Host "== 1/4 read pubspec version ==" -ForegroundColor Cyan
$pubspec = Get-Content -Raw -LiteralPath $pubspecPath
$match = [regex]::Match(
    $pubspec,
    '(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)(?:\+([0-9]+))?\s*$'
)
if (-not $match.Success) {
    throw "Cannot parse 'version: x.y.z+build' from pubspec.yaml"
}
$version = $match.Groups[1].Value
$buildNumber = if ($match.Groups[2].Success) { [int]$match.Groups[2].Value } else { 0 }
Write-Host "version=$version build=$buildNumber" -ForegroundColor Green

Write-Host "== 2/4 flutter build windows --release ==" -ForegroundColor Cyan
if ($SkipBuild) {
    Write-Warning "Skipping Flutter build (-SkipBuild)."
    if (-not (Test-Path -LiteralPath (Join-Path $releaseDir "Kirami.exe"))) {
        throw "Release output is missing: $releaseDir"
    }
} else {
    $flutterCmd = Get-Command flutter -ErrorAction SilentlyContinue
    $flutter = if ($flutterCmd) { $flutterCmd.Source } else { $null }
    if (-not $flutter -and $env:FLUTTER_ROOT) {
        $candidate = Join-Path $env:FLUTTER_ROOT "bin\flutter.bat"
        if (Test-Path -LiteralPath $candidate) { $flutter = $candidate }
    }
    if (-not $flutter) {
        throw "flutter was not found. Add Flutter to PATH or set FLUTTER_ROOT."
    }
    Push-Location $root
    try {
        $buildArgs = @("build", "windows", "--release")
        foreach ($define in $DartDefine) {
            if (-not [string]::IsNullOrWhiteSpace($define)) {
                $buildArgs += "--dart-define=$define"
            }
        }
        & $flutter @buildArgs
        if ($LASTEXITCODE -ne 0) { throw "flutter build windows --release failed ($LASTEXITCODE)" }
    } finally {
        Pop-Location
    }
}
$legacyExe = Join-Path $releaseDir "PiliPala.exe"
if (Test-Path -LiteralPath $legacyExe) {
    Remove-Item -LiteralPath $legacyExe -Force
    Write-Host "Removed legacy binary: $legacyExe" -ForegroundColor Yellow
}
if (-not (Test-Path -LiteralPath (Join-Path $releaseDir "Kirami.exe"))) {
    throw "Release output is missing: $releaseDir"
}

Write-Host "== 2a/4 verify no bundled ASR artifacts ==" -ForegroundColor Cyan
$releaseFull = [IO.Path]::GetFullPath($releaseDir).TrimEnd('\')
$forbiddenArtifacts = @()
foreach ($item in (Get-ChildItem -LiteralPath $releaseFull -Recurse -Force)) {
    $relative = $item.FullName.Substring($releaseFull.Length).TrimStart('\')
    $relativeLower = $relative.Replace('\', '/').ToLowerInvariant()
    $nameLower = $item.Name.ToLowerInvariant()
    $isForbidden =
        ($nameLower -like 'kirami-asr*') -or
        ($nameLower -like 'onnxruntime*.dll') -or
        ($nameLower -like 'sherpa-onnx*.dll') -or
        ($nameLower -like '*.onnx') -or
        ($nameLower -like 'ggml*.dll') -or
        ($nameLower -like '*.gguf') -or
        ($nameLower -like 'fsmn-vad*') -or
        ($nameLower -like 'silero*') -or
        ($relativeLower -like 'plugins/*') -or
        ($relativeLower -like 'models/zh_en/*') -or
        ($relativeLower -like 'models/multi/*')
    if ($isForbidden) {
        $forbiddenArtifacts += $relative
    }
}
if ($forbiddenArtifacts.Count -gt 0) {
    $list = ($forbiddenArtifacts | Sort-Object | Select-Object -First 20) -join ", "
    throw "Main Release directory contains forbidden ASR/plugin artifacts: $list"
}
Write-Host "ASR gate: main Release directory is clean" -ForegroundColor Green

Write-Host "== 2b/4 verify bundled libmpv ==" -ForegroundColor Cyan
$libmpvPath = Join-Path $releaseDir "libmpv-2.dll"
if (-not (Test-Path -LiteralPath $libmpvPath -PathType Leaf)) {
    throw "Release output is missing libmpv-2.dll: $libmpvPath. Run scripts\prepare_libmpv.ps1 first."
}
$libmpvItem = Get-Item -LiteralPath $libmpvPath
$libmpvHash = (Get-FileHash -LiteralPath $libmpvPath -Algorithm SHA256).Hash.ToLowerInvariant()
$hasFullLibmpv = ($libmpvItem.Length -eq $expectedLibmpvSize) -and ($libmpvHash -eq $expectedLibmpvSha256)
$hasStrippedLibmpv = ($libmpvItem.Length -eq $strippedLibmpvSize) -and ($libmpvHash -eq $strippedLibmpvSha256)
if ($hasFullLibmpv) {
    Write-Host "libmpv: pinned full 0.42 build verified ($libmpvHash)" -ForegroundColor Green
} elseif ($AllowStrippedLibmpv -and $hasStrippedLibmpv) {
    Write-Warning "libmpv: using known stripped 0.36 build (-AllowStrippedLibmpv); dynamic audio filters are unavailable."
} else {
    $message = "libmpv-2.dll verification failed (size=$($libmpvItem.Length), sha256=$libmpvHash). " +
        "Run scripts\prepare_libmpv.ps1 to install the pinned 0.42 build, " +
        "or pass -AllowStrippedLibmpv to allow the known stripped 0.36 fallback."
    throw $message
}

Write-Host "== 3/4 compile Inno Setup installer ==" -ForegroundColor Cyan
if (-not (Test-Path -LiteralPath $issPath)) { throw "Missing installer script: $issPath" }

$isccCandidates = @()
if ($env:LOCALAPPDATA) {
    $isccCandidates += (Join-Path $env:LOCALAPPDATA "Programs\Inno Setup 6\ISCC.exe")
}
if ($env:ProgramFiles) {
    $isccCandidates += (Join-Path $env:ProgramFiles "Inno Setup 6\ISCC.exe")
}
if (${env:ProgramFiles(x86)}) {
    $isccCandidates += (Join-Path ${env:ProgramFiles(x86)} "Inno Setup 6\ISCC.exe")
}
$iscc = $isccCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $iscc) {
    $cmd = Get-Command ISCC.exe -ErrorAction SilentlyContinue
    if ($cmd) { $iscc = $cmd.Source }
}
if (-not $iscc) {
    throw "Inno Setup 6 ISCC.exe was not found. Install it with: winget install JRSoftware.InnoSetup"
}

$languagePath = Join-Path $root "installer\Languages\ChineseSimplified.isl"
if (-not (Test-Path -LiteralPath $languagePath)) {
    throw "Missing bundled installer language file: $languagePath"
}
foreach ($utf8File in @($issPath, $languagePath)) {
    $bytes = [System.IO.File]::ReadAllBytes($utf8File)
    if ($bytes.Length -lt 3 -or $bytes[0] -ne 0xEF -or $bytes[1] -ne 0xBB -or $bytes[2] -ne 0xBF) {
        throw "$utf8File must be UTF-8 with BOM."
    }
}
Write-Host "language:  ChineseSimplified.isl (UTF-8 BOM)" -ForegroundColor Green

New-Item -ItemType Directory -Force -Path $distDir | Out-Null
$isccArgs = @("/DAppVersion=$version", "/DOutputDir=$distDir", $issPath)
$isccOutput = & $iscc @isccArgs 2>&1
$isccOutput | ForEach-Object { Write-Host $_ }
if ($LASTEXITCODE -ne 0) { throw "ISCC failed ($LASTEXITCODE)" }
$keyWarnings = $isccOutput | Select-String -Pattern "unrecognized message|message key" -CaseSensitive:$false
if ($keyWarnings) {
    throw "ISCC reported message-key warnings: $keyWarnings"
}

$setupPath = Join-Path $distDir "Kirami-Setup-$version-x64.exe"
if (-not (Test-Path -LiteralPath $setupPath)) {
    throw "Installer was not produced: $setupPath"
}

Write-Host "== 4/4 hash + latest.json ==" -ForegroundColor Cyan
# Sandboxed build environments can label generated files Low integrity. An
# unelevated Inno Setup loader then cannot create its %TEMP%\is-*.tmp folder
# (error 5); running as administrator only masks the problem. Normalize the
# artifact and its directory to Medium so a normal double-click install works.
& icacls $distDir /setintegritylevel "(OI)(CI)Medium" | Out-Null
if ($LASTEXITCODE -ne 0) { throw "Failed to normalize dist integrity level." }
& icacls $setupPath /setintegritylevel Medium | Out-Null
if ($LASTEXITCODE -ne 0) { throw "Failed to normalize installer integrity level." }

$sha256 = (Get-FileHash -LiteralPath $setupPath -Algorithm SHA256).Hash.ToLowerInvariant()
$fileSize = (Get-Item -LiteralPath $setupPath).Length
$downloadUrl = "$($DownloadBaseUrl.TrimEnd('/'))/Kirami-Setup-$version-x64.exe"
$fallbackUrl = "$($FallbackBaseUrl.TrimEnd('/'))/v$version/Kirami-Setup-$version-x64.exe"
if ([string]::IsNullOrWhiteSpace($Highlights)) {
    $Highlights = "Describe the highlights for $version here."
}
if ($Added.Count -eq 0) { $Added = @("Describe a new feature here.") }
if ($Improved.Count -eq 0) { $Improved = @("Describe an improvement here.") }
if ($Fixed.Count -eq 0) { $Fixed = @("Describe a fix here.") }
if ([string]::IsNullOrWhiteSpace($ReleaseNotesUrl)) {
    $ReleaseNotesUrl = "https://github.com/notrespond/Kirami/releases/tag/v$version"
}
# Keep the legacy flat list for older clients while new clients render the
# structured highlights/sections.
$changelog = @($Highlights) + $Added + $Improved + $Fixed
$manifest = [ordered]@{
    version = $version
    buildNumber = $buildNumber
    channel = $Channel
    releaseDate = (Get-Date).ToString("yyyy-MM-dd")
    mandatory = $false
    highlights = $Highlights
    sections = [ordered]@{
        added = @($Added)
        improved = @($Improved)
        fixed = @($Fixed)
    }
    changelog = $changelog
    downloadUrl = $downloadUrl
    fallbackUrl = $fallbackUrl
    sha256 = $sha256
    fileSize = [long]$fileSize
    releaseNotesUrl = $ReleaseNotesUrl
}
$manifestPath = Join-Path $distDir "latest.json"
$json = $manifest | ConvertTo-Json -Depth 6
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($manifestPath, $json + [Environment]::NewLine, $utf8NoBom)

# Publish the bundled changelog alongside the manifest so the app can merge
# remote history when available. Keep assets\changelog.json up to date.
$changelogAsset = Join-Path $root "assets\changelog.json"
if (Test-Path -LiteralPath $changelogAsset) {
    Copy-Item -LiteralPath $changelogAsset -Destination (Join-Path $distDir "changelog.json") -Force
    Write-Host "changelog: $(Join-Path $distDir 'changelog.json')" -ForegroundColor Green
} else {
    Write-Warning "assets\changelog.json is missing; remote changelog will not be produced."
}

Write-Host ""
Write-Host "installer: $setupPath" -ForegroundColor Green
Write-Host "size:      $fileSize bytes" -ForegroundColor Green
Write-Host "sha256:    $sha256" -ForegroundColor Green
Write-Host "manifest:  $manifestPath" -ForegroundColor Green
if ($FallbackBaseUrl -match 'REPLACE_') {
    Write-Warning "fallbackUrl still uses the placeholder repository. Edit dist\latest.json or pass -FallbackBaseUrl."
}
Write-Host "Upload the installer and latest.json to the static update directory."
