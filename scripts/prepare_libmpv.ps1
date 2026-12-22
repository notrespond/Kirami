param(
    [switch]$VerifyOnly,
    [switch]$Force
)

# Prepares the full libmpv build used for hybrid audio normalization.
# This script is deliberately ASCII-only: Windows PowerShell 5.1 reads
# BOM-less UTF-8 scripts using the system ANSI code page.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File scripts\prepare_libmpv.ps1 -VerifyOnly
#   powershell -ExecutionPolicy Bypass -File scripts\prepare_libmpv.ps1
#   powershell -ExecutionPolicy Bypass -File scripts\prepare_libmpv.ps1 -Force

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$projectRoot = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path -LiteralPath (Join-Path $projectRoot 'pubspec.yaml'))) {
    throw 'Run this script from a Flutter Kirami checkout.'
}

$targetDir = Join-Path $projectRoot 'windows\third_party\libmpv'
$target = Join-Path $targetDir 'libmpv-2.dll'

# Pinned shinchiro/mpv-winbuild-cmake release 20261210 (mpv-dev x86_64).
$expectedVersion = 'mpv v0.42.0-269-gafd386480'
$expectedSha256 = '0cdea144d82472c0fa7b74e6184d30cbea123d2bcad9f4f8dec9bded4fccb62a'
$expectedSize = 123267584
$archiveUrl = 'https://github.com/shinchiro/mpv-winbuild-cmake/releases/download/20261210/mpv-dev-x86_64-20261210-git-afd386480c.7z'
$archiveSha256 = '9f7cb0c52e4e1297aa5ab2e33fe59273b81646a8d93b9361042d8d4c875d3af5'
$archiveSize = 32156873

function Test-LibmpvFile([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return [pscustomobject]@{ Ok = $false; Reason = "missing: $Path" }
    }
    $item = Get-Item -LiteralPath $Path
    if ($item.Length -ne $expectedSize) {
        return [pscustomobject]@{
            Ok = $false
            Reason = "unexpected size $($item.Length), expected $expectedSize"
        }
    }
    $hash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($hash -ne $expectedSha256) {
        return [pscustomobject]@{ Ok = $false; Reason = "SHA-256 mismatch: $hash" }
    }
    return [pscustomobject]@{ Ok = $true; Reason = "SHA-256=$hash" }
}

$initial = Test-LibmpvFile $target
if ($VerifyOnly) {
    if (-not $initial.Ok) {
        Write-Host "libmpv verification failed: $($initial.Reason)" -ForegroundColor Red
        exit 1
    }
    Write-Host "libmpv OK: $expectedVersion ($expectedSize bytes) $($initial.Reason)" -ForegroundColor Green
    Write-Host "source: $archiveUrl"
    exit 0
}

if ($initial.Ok -and -not $Force) {
    Write-Host "libmpv OK: $expectedVersion ($expectedSize bytes) $($initial.Reason)" -ForegroundColor Green
    exit 0
}
if (-not $initial.Ok -and (Test-Path -LiteralPath $target) -and -not $Force) {
    throw "Existing libmpv-2.dll does not match the pinned build ($($initial.Reason)). Use -Force to replace it."
}

$tempParent = [IO.Path]::GetTempPath()
if (-not (Test-Path -LiteralPath $tempParent)) { throw 'Temporary directory is unavailable.' }
$tempRoot = Join-Path $tempParent ('kirami-libmpv-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tempRoot | Out-Null
try {
    $archive = Join-Path $tempRoot 'mpv-dev.7z'
    & curl.exe --fail --location --silent --show-error --connect-timeout 15 --max-time 1800 --output $archive $archiveUrl
    if ($LASTEXITCODE -ne 0) { throw "Download failed ($LASTEXITCODE): $archiveUrl" }
    $archiveItem = Get-Item -LiteralPath $archive
    if ($archiveItem.Length -ne $archiveSize) {
        throw "Archive size mismatch: got $($archiveItem.Length), expected $archiveSize."
    }
    $actualArchiveHash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualArchiveHash -ne $archiveSha256) {
        throw "Archive SHA-256 mismatch: got $actualArchiveHash, expected $archiveSha256."
    }

    $extractRoot = Join-Path $tempRoot 'extract'
    New-Item -ItemType Directory -Path $extractRoot | Out-Null
    $extracted = $false

    $sevenZipCandidates = @()
    $sevenZipCmd = Get-Command 7z.exe -ErrorAction SilentlyContinue
    if ($sevenZipCmd) { $sevenZipCandidates += $sevenZipCmd.Source }
    foreach ($root in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if ($root) {
            $candidate = Join-Path $root '7-Zip\7z.exe'
            if ((Test-Path -LiteralPath $candidate) -and ($sevenZipCandidates -notcontains $candidate)) {
                $sevenZipCandidates += $candidate
            }
        }
    }
    foreach ($sevenZip in $sevenZipCandidates) {
        & $sevenZip x -y "-o$extractRoot" $archive | Out-Null
        if ($LASTEXITCODE -eq 0) { $extracted = $true; break }
    }
    if (-not $extracted) {
        $tarCmd = Get-Command tar.exe -ErrorAction SilentlyContinue
        if ($tarCmd) {
            & $tarCmd.Source -xf $archive -C $extractRoot
            if ($LASTEXITCODE -eq 0) { $extracted = $true }
        }
    }
    if (-not $extracted) {
        throw 'Unable to extract the 7z archive. Install 7-Zip or ensure Windows bsdtar (tar.exe) is available.'
    }

    $matches = @(Get-ChildItem -LiteralPath $extractRoot -Filter 'libmpv-2.dll' -File -Recurse)
    if ($matches.Count -ne 1) {
        throw "Expected exactly one libmpv-2.dll in the archive, found $($matches.Count)."
    }
    $staged = $matches[0].FullName
    $stagedState = Test-LibmpvFile $staged
    if (-not $stagedState.Ok) {
        throw "Extracted libmpv-2.dll failed verification: $($stagedState.Reason)"
    }

    New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
    Copy-Item -LiteralPath $staged -Destination $target -Force
    $finalState = Test-LibmpvFile $target
    if (-not $finalState.Ok) {
        throw "Installed libmpv-2.dll failed verification: $($finalState.Reason)"
    }
    Write-Host "libmpv installed: $expectedVersion ($expectedSize bytes) $($finalState.Reason)" -ForegroundColor Green
    Write-Host "source: $archiveUrl"
    Write-Host "license: GPLv3 upstream build (FFmpeg --enable-gpl --enable-version3); see assets\licenses\libmpv_NOTICE.md"
}
finally {
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force
    }
}
