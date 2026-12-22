# Downloads and verifies the pinned sherpa-onnx runtime and X-ASR zh-en model
# used by the standalone kirami-asr sidecar (phase 1).
#
# This script is deliberately ASCII-only: Windows PowerShell 5.1 reads
# BOM-less UTF-8 scripts using the system ANSI code page.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File scripts\prepare_kirami_asr.ps1
#   powershell -ExecutionPolicy Bypass -File scripts\prepare_kirami_asr.ps1 -VerifyOnly

param(
    [string]$DepsDir = "",
    [switch]$VerifyOnly
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$root = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path -LiteralPath (Join-Path $root "pubspec.yaml"))) {
    throw "Run this script from a Kirami checkout."
}

if ([string]::IsNullOrWhiteSpace($DepsDir)) {
    $depsDir = Join-Path $root "build\kirami-asr-deps"
} elseif (-not [IO.Path]::IsPathRooted($DepsDir)) {
    $depsDir = Join-Path $root $DepsDir
}
$depsDir = [IO.Path]::GetFullPath($depsDir)
New-Item -ItemType Directory -Force -Path $depsDir | Out-Null

$runtimeVersion = "v2.0.4"
$runtimeArchiveName = "sherpa-onnx-v2.0.4-win-x64-shared-MT-Release-no-tts.tar.bz2"
$runtimeUrl = "https://github.com/k2-fsa/sherpa-onnx/releases/download/$runtimeVersion/$runtimeArchiveName"
$runtimeSha256 = "156c0bc9d11c2e487988af145b1884e52b407930e4fbe5f0ff16fb65c7a639a8"
$runtimeSize = 32427158
$runtimeDirName = "sherpa-onnx-v2.0.4-win-x64-shared-MT-Release-no-tts"

$modelArchiveName = "sherpa-onnx-x-asr-480ms-streaming-zipformer-transducer-zh-en-int8-2026-06-05.tar.bz2"
$modelUrl = "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/$modelArchiveName"
$modelSha256 = "14919f03b74d9001fc8f2689c2ab1ea42c436db269e8c809144492f41612bfff"
$modelSize = 134369642
$modelDirName = "sherpa-onnx-x-asr-480ms-streaming-zipformer-transducer-zh-en-int8-2026-06-05"

function Get-FileSha256([string]$Path) {
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Get-PinnedArchive([string]$Url, [string]$Target, [string]$Sha256, [long]$Size) {
    if (Test-Path -LiteralPath $Target -PathType Leaf) {
        $item = Get-Item -LiteralPath $Target
        if ($item.Length -eq $Size -and (Get-FileSha256 $Target) -eq $Sha256) {
            Write-Host "cache OK: $Target" -ForegroundColor Green
            return
        }
        Write-Warning "cached archive mismatch, re-downloading: $Target"
        Remove-Item -LiteralPath $Target -Force
    }
    if ($VerifyOnly) {
        throw "missing archive in -VerifyOnly mode: $Target"
    }
    $part = "$Target.part"
    if (Test-Path -LiteralPath $part) { Remove-Item -LiteralPath $part -Force }
    Write-Host "download: $Url" -ForegroundColor Cyan
    & curl.exe --fail --location --retry 3 --connect-timeout 20 --output $part $Url
    if ($LASTEXITCODE -ne 0) {
        if (Test-Path -LiteralPath $part) { Remove-Item -LiteralPath $part -Force }
        throw "download failed ($LASTEXITCODE): $Url"
    }
    $actualSize = (Get-Item -LiteralPath $part).Length
    if ($actualSize -ne $Size) {
        Remove-Item -LiteralPath $part -Force
        throw "archive size mismatch: got $actualSize expected $Size"
    }
    $actualSha = Get-FileSha256 $part
    if ($actualSha -ne $Sha256) {
        Remove-Item -LiteralPath $part -Force
        throw "archive SHA-256 mismatch: got $actualSha expected $Sha256"
    }
    Move-Item -LiteralPath $part -Destination $Target -Force
    Write-Host "verified: $Target" -ForegroundColor Green
}

function Expand-PinnedArchive([string]$Archive, [string]$RootName, [string[]]$RequiredFiles) {
    $dir = Join-Path $depsDir $RootName
    $missing = $false
    foreach ($rel in $RequiredFiles) {
        if (-not (Test-Path -LiteralPath (Join-Path $dir $rel) -PathType Leaf)) {
            $missing = $true
            break
        }
    }
    if ($missing) {
        if ($VerifyOnly) {
            throw "extracted files missing in -VerifyOnly mode: $dir"
        }
        if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
        Write-Host "extract: $Archive -> $depsDir" -ForegroundColor Cyan
        & tar.exe -xjf $Archive -C $depsDir
        if ($LASTEXITCODE -ne 0) { throw "tar extraction failed ($LASTEXITCODE): $Archive" }
    }
    foreach ($rel in $RequiredFiles) {
        $f = Join-Path $dir $rel
        if (-not (Test-Path -LiteralPath $f -PathType Leaf)) {
            throw "required file missing after extraction: $f"
        }
    }
    Write-Host "ready: $dir" -ForegroundColor Green
    return $dir
}

$runtimeArchive = Join-Path $depsDir $runtimeArchiveName
$modelArchive = Join-Path $depsDir $modelArchiveName
Get-PinnedArchive $runtimeUrl $runtimeArchive $runtimeSha256 $runtimeSize
Get-PinnedArchive $modelUrl $modelArchive $modelSha256 $modelSize

$runtimeDir = Expand-PinnedArchive $runtimeArchive $runtimeDirName @(
    "include\sherpa-onnx\c-api\c-api.h",
    "lib\sherpa-onnx-c-api.lib",
    "lib\sherpa-onnx-c-api.dll",
    "lib\onnxruntime.lib",
    "lib\onnxruntime.dll",
    "lib\onnxruntime_providers_shared.dll"
)
$modelDir = Expand-PinnedArchive $modelArchive $modelDirName @(
    "encoder.int8.onnx",
    "decoder.onnx",
    "joiner.int8.onnx",
    "tokens.txt"
)

Write-Host "runtime: $runtimeDir"
Write-Host "model:   $modelDir"
Write-Host "prepare_kirami_asr OK" -ForegroundColor Green
