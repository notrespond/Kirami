# Packages the standalone kirami-asr-sensevoice sidecar runtime and
# SenseVoiceSmall Q8 + FSMN-VAD models into deterministic flat zip archives,
# then merges `profiles` into dist\asr\asr-manifest.json while keeping legacy
# top-level schema=1 fields (runtime, models.zh_en) intact for older clients.
# Does not upload or publish anything.
#
# This script is deliberately ASCII-only: Windows PowerShell 5.1 reads
# BOM-less UTF-8 scripts using the system ANSI code page.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File scripts\package_kirami_asr_sensevoice.ps1

param(
    [string]$RuntimeDir = "",
    [string]$ModelDir = "",
    [string]$OutputDir = "",
    [string]$BaseManifestPath = "",
    [string]$MirrorBaseUrl = "",
    [string]$HttpsBaseUrl = "https://kirami.otakusdremingworld.xyz/asr",
    [string]$GithubReleaseBaseUrl = "https://github.com/notrespond/kirami-releases/releases/download/asr-sensevoice-2026-12-21"
)

$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path -LiteralPath (Join-Path $root "pubspec.yaml"))) {
    throw "Run this script from a Kirami checkout."
}

function Resolve-PathDefault([string]$Value, [string]$Default) {
    if ([string]::IsNullOrWhiteSpace($Value)) {
        return [IO.Path]::GetFullPath($Default)
    }
    if ([IO.Path]::IsPathRooted($Value)) {
        return [IO.Path]::GetFullPath($Value)
    }
    return [IO.Path]::GetFullPath((Join-Path $root $Value))
}

$runtimeDir = Resolve-PathDefault $RuntimeDir (Join-Path $root "build\kirami-asr-sensevoice\Release")
$modelDir = Resolve-PathDefault $ModelDir (Join-Path $root "build\sensevoice-poc\models")
$outDir = Resolve-PathDefault $OutputDir (Join-Path $root "dist\asr")
$manifestPath = Join-Path $outDir "asr-manifest.json"
$baseManifest = Resolve-PathDefault $BaseManifestPath $manifestPath
$noticePath = Join-Path $root "assets\licenses\ASR_NOTICE.md"

$runtimeId = "sensevoice-ggml-vulkan-win-x64"
$runtimeVersion = "0.1.0-1"
$modelPack = "multi"
$modelId = "sensevoice-small-q8-2026-12-21"
$modelVersion = "2026-12-21"

$runtimeZipName = "kirami-asr-sensevoice-runtime-$runtimeVersion-win-x64.zip"
$modelZipName = "kirami-asr-sensevoice-small-q8-$modelVersion.zip"
$runtimeRel = "runtime/$runtimeZipName"
$modelRel = "models/$modelPack/$modelZipName"

$runtimeRequired = @("kirami-asr-sensevoice.exe")
$modelRequired = @("sensevoice-small-q8.gguf", "fsmn-vad.gguf")

foreach ($name in $runtimeRequired) {
    $p = Join-Path $runtimeDir $name
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) {
        throw "Runtime file missing: $p (run scripts\build_kirami_asr_sensevoice.ps1 first)"
    }
    if ((Get-Item -LiteralPath $p).Length -le 0) {
        throw "Runtime file is empty: $p"
    }
}
foreach ($name in $modelRequired) {
    $p = Join-Path $modelDir $name
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) {
        throw "Model file missing: $p"
    }
    if ((Get-Item -LiteralPath $p).Length -le 0) {
        throw "Model file is empty: $p"
    }
}
if (-not (Test-Path -LiteralPath $noticePath -PathType Leaf)) {
    throw "License notice missing: $noticePath"
}
if (-not (Test-Path -LiteralPath $baseManifest -PathType Leaf)) {
    throw "Base manifest missing: $baseManifest (run scripts\package_kirami_asr.ps1 first)"
}

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

function New-FlatZip([string]$Destination, $Entries) {
    $dir = Split-Path -Parent $Destination
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }
    if (Test-Path -LiteralPath $Destination) {
        Remove-Item -LiteralPath $Destination -Force
    }
    $stream = [IO.File]::Open($Destination, [IO.FileMode]::CreateNew)
    $zip = New-Object System.IO.Compression.ZipArchive(
        $stream,
        [System.IO.Compression.ZipArchiveMode]::Create,
        $false
    )
    try {
        foreach ($entry in $Entries) {
            $zipEntry = $zip.CreateEntry(
                $entry.Name,
                [System.IO.Compression.CompressionLevel]::Optimal
            )
            $zipEntry.LastWriteTime = [DateTimeOffset]::new(
                2020, 1, 1, 0, 0, 0, [TimeSpan]::Zero
            )
            $out = $zipEntry.Open()
            $in = [IO.File]::OpenRead($entry.Path)
            try {
                $in.CopyTo($out)
            } finally {
                $in.Dispose()
                $out.Dispose()
            }
        }
    } finally {
        $zip.Dispose()
        $stream.Dispose()
    }
}

$runtimeEntries = @()
$runtimeInstalledBytes = [long]0
foreach ($name in $runtimeRequired) {
    $full = Join-Path $runtimeDir $name
    $runtimeInstalledBytes += (Get-Item -LiteralPath $full).Length
    $runtimeEntries += [pscustomobject]@{
        Name = $name
        Path = $full
    }
}
$noticeBytes = (Get-Item -LiteralPath $noticePath).Length
$runtimeInstalledBytes += $noticeBytes
$runtimeEntries += [pscustomobject]@{
    Name = "LICENSES/ASR_NOTICE.md"
    Path = $noticePath
}

$modelEntries = @()
$modelInstalledBytes = [long]0
foreach ($name in $modelRequired) {
    $full = Join-Path $modelDir $name
    $modelInstalledBytes += (Get-Item -LiteralPath $full).Length
    $modelEntries += [pscustomobject]@{
        Name = $name
        Path = $full
    }
}
$modelInstalledBytes += $noticeBytes
$modelEntries += [pscustomobject]@{
    Name = "LICENSES/ASR_NOTICE.md"
    Path = $noticePath
}

$runtimeZip = Join-Path (Join-Path $outDir "runtime") $runtimeZipName
$modelZip = Join-Path (Join-Path (Join-Path $outDir "models") $modelPack) $modelZipName
New-FlatZip $runtimeZip $runtimeEntries
New-FlatZip $modelZip $modelEntries

function Get-Sha256Lower([string]$Path) {
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

$runtimeSha = Get-Sha256Lower $runtimeZip
$runtimeSize = [long](Get-Item -LiteralPath $runtimeZip).Length
$modelSha = Get-Sha256Lower $modelZip
$modelSize = [long](Get-Item -LiteralPath $modelZip).Length
$svInstalledTotal = $runtimeInstalledBytes + $modelInstalledBytes

$mirror = $MirrorBaseUrl.TrimEnd("/")
$https = $HttpsBaseUrl.TrimEnd("/")
$github = $GithubReleaseBaseUrl.TrimEnd("/")
$runtimeUrls = @(
    "$mirror/$runtimeRel",
    "$https/$runtimeRel"
)
$modelUrls = @(
    "$mirror/$modelRel",
    "$https/$modelRel"
)
if (-not [string]::IsNullOrWhiteSpace($github)) {
    $runtimeUrls += "$github/$runtimeZipName"
    $modelUrls += "$github/$modelZipName"
}

$existing = Get-Content -Raw -LiteralPath $baseManifest | ConvertFrom-Json
if ($existing.schema -ne 1 -or $existing.plugin -ne "asr" -or $existing.protocol -ne 1) {
    throw "Base manifest schema mismatch in $baseManifest"
}

# Build merged manifest preserving top-level runtime + models.zh_en unchanged
# so older clients ignore `profiles` and do not miscompute download size.
$cpuRuntime = $existing.runtime
$cpuModel = $existing.models.zh_en
$cpuRuntimeFiles = @($cpuRuntime.files)
if ($cpuRuntimeFiles.Count -eq 0) {
    $cpuRuntimeFiles = @(
        "kirami-asr.exe",
        "sherpa-onnx-c-api.dll",
        "onnxruntime.dll",
        "onnxruntime_providers_shared.dll"
    )
}
$cpuModelFiles = @("encoder.int8.onnx", "decoder.onnx", "joiner.int8.onnx", "tokens.txt")

$manifest = [ordered]@{
    schema = 1
    plugin = "asr"
    protocol = 1
    runtime = $cpuRuntime
    models = [ordered]@{
        zh_en = $cpuModel
    }
    profiles = [ordered]@{
        zipformer_zh_en_cpu = [ordered]@{
            backend = "cpu"
            markerFile = "installed.json"
            installedBytes = [long]192900000
            runtime = $cpuRuntime
            model = [ordered]@{
                pack = "zh_en"
                id = $cpuModel.id
                version = $cpuModel.version
                languages = @($cpuModel.languages)
                chunkMs = [int]$cpuModel.chunkMs
                punct = [bool]$cpuModel.punct
                files = $cpuModelFiles
                license = $cpuModel.license
                archive = $cpuModel.archive
            }
            requiredRuntimeFiles = $cpuRuntimeFiles
            requiredModelFiles = $cpuModelFiles
        }
        sensevoice_multi_vulkan = [ordered]@{
            backend = "vulkan"
            markerFile = "installed_sensevoice.json"
            installedBytes = [long]$svInstalledTotal
            runtime = [ordered]@{
                id = $runtimeId
                version = $runtimeVersion
                platform = "windows-x64"
                entry = "kirami-asr-sensevoice.exe"
                files = $runtimeRequired
                archive = [ordered]@{
                    urls = $runtimeUrls
                    size = $runtimeSize
                    sha256 = $runtimeSha
                }
            }
            model = [ordered]@{
                pack = $modelPack
                id = $modelId
                version = $modelVersion
                languages = @("auto", "zh", "en", "ja", "ko", "yue")
                chunkMs = 500
                punct = $true
                files = $modelRequired
                license = [ordered]@{
                    spdx = "Apache-2.0"
                    notice = "SenseVoiceSmall-GGUF / fsmn-vad-GGUF / llama.cpp / FunASR NOTICE"
                }
                archive = [ordered]@{
                    urls = $modelUrls
                    size = $modelSize
                    sha256 = $modelSha
                }
            }
            requiredRuntimeFiles = $runtimeRequired
            requiredModelFiles = $modelRequired
        }
    }
}

$json = $manifest | ConvertTo-Json -Depth 12
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($manifestPath, $json + [Environment]::NewLine, $utf8NoBom)

Write-Host "sensevoice runtime zip: $runtimeZip" -ForegroundColor Green
Write-Host "  size=$runtimeSize sha256=$runtimeSha"
Write-Host "sensevoice model zip:   $modelZip" -ForegroundColor Green
Write-Host "  size=$modelSize sha256=$modelSha"
Write-Host "sensevoice total download bytes:  $($runtimeSize + $modelSize)"
Write-Host "sensevoice total installed bytes: $svInstalledTotal"
Write-Host "manifest: $manifestPath" -ForegroundColor Green
Write-Host "package_kirami_asr_sensevoice OK (no upload performed)" -ForegroundColor Green
