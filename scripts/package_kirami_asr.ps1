# Packages the standalone kirami-asr sidecar runtime and zh_en model into
# deterministic flat zip archives and writes asr-manifest.json under dist\asr.
# Does not upload or publish anything.
#
# This script is deliberately ASCII-only: Windows PowerShell 5.1 reads
# BOM-less UTF-8 scripts using the system ANSI code page.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File scripts\package_kirami_asr.ps1
#
# Output layout (upload as-is to your static mirror /asr directory):
#   dist\asr\asr-manifest.json
#   dist\asr\runtime\kirami-asr-runtime-2.0.4-1-win-x64.zip
#   dist\asr\models\zh_en\kirami-asr-zh-en-2026-06-05.zip

param(
    [string]$RuntimeDir = "",
    [string]$ModelDir = "",
    [string]$OutputDir = "",
    [string]$MirrorBaseUrl = "",
    [string]$HttpsBaseUrl = "https://kirami.otakusdremingworld.xyz/asr",
    [string]$GithubReleaseBaseUrl = "https://github.com/notrespond/kirami-releases/releases/download/asr-2026-06-05"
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

if ([string]::IsNullOrWhiteSpace($RuntimeDir)) {
    $runtimeDir = Join-Path $root "build\kirami-asr\Release"
} else {
    $runtimeDir = Resolve-PathDefault $RuntimeDir ""
}
if ([string]::IsNullOrWhiteSpace($ModelDir)) {
    $modelDir = Join-Path $root "build\kirami-asr-deps\sherpa-onnx-x-asr-480ms-streaming-zipformer-transducer-zh-en-int8-2026-06-05"
} else {
    $modelDir = Resolve-PathDefault $ModelDir ""
}
if ([string]::IsNullOrWhiteSpace($OutputDir)) {
    $outDir = Join-Path $root "dist\asr"
} else {
    $outDir = Resolve-PathDefault $OutputDir ""
}
$noticePath = Join-Path $root "assets\licenses\ASR_NOTICE.md"

$runtimeId = "sherpa-onnx-v2.0.4-win-x64-mt-cpu"
$runtimeVersion = "2.0.4-1"
$modelPack = "zh_en"
$modelId = "x-asr-480ms-zh-en-int8-2026-06-05"
$modelVersion = "2026-06-05"
$runtimeZipName = "kirami-asr-runtime-$runtimeVersion-win-x64.zip"
$modelZipName = "kirami-asr-zh-en-$modelVersion.zip"
$runtimeRel = "runtime/$runtimeZipName"
$modelRel = "models/$modelPack/$modelZipName"

$runtimeRequired = @(
    "kirami-asr.exe",
    "sherpa-onnx-c-api.dll",
    "onnxruntime.dll",
    "onnxruntime_providers_shared.dll"
)
$modelRequired = @(
    "encoder.int8.onnx",
    "decoder.onnx",
    "joiner.int8.onnx",
    "tokens.txt"
)
$modelOptional = @("bpe.model")

foreach ($name in $runtimeRequired) {
    $p = Join-Path $runtimeDir $name
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) {
        throw "Runtime file missing: $p (run scripts\build_kirami_asr.ps1 first)"
    }
    if ((Get-Item -LiteralPath $p).Length -le 0) {
        throw "Runtime file is empty: $p"
    }
}
foreach ($name in $modelRequired) {
    $p = Join-Path $modelDir $name
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) {
        throw "Model file missing: $p (run scripts\prepare_kirami_asr.ps1 first)"
    }
    if ((Get-Item -LiteralPath $p).Length -le 0) {
        throw "Model file is empty: $p"
    }
}
if (-not (Test-Path -LiteralPath $noticePath -PathType Leaf)) {
    throw "License notice missing: $noticePath"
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
foreach ($name in $runtimeRequired) {
    $runtimeEntries += [pscustomobject]@{
        Name = $name
        Path = (Join-Path $runtimeDir $name)
    }
}
$runtimeEntries += [pscustomobject]@{
    Name = "LICENSES/ASR_NOTICE.md"
    Path = $noticePath
}

$modelEntries = @()
foreach ($name in $modelRequired) {
    $modelEntries += [pscustomobject]@{
        Name = $name
        Path = (Join-Path $modelDir $name)
    }
}
foreach ($name in $modelOptional) {
    $p = Join-Path $modelDir $name
    if (Test-Path -LiteralPath $p -PathType Leaf) {
        $modelEntries += [pscustomobject]@{
            Name = $name
            Path = $p
        }
    }
}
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

$mirror = $MirrorBaseUrl.TrimEnd("/")
$https = $HttpsBaseUrl.TrimEnd("/")
$github = $GithubReleaseBaseUrl.TrimEnd("/")
$runtimeZipBase = [IO.Path]::GetFileName($runtimeZip)
$modelZipBase = [IO.Path]::GetFileName($modelZip)
$runtimeUrls = @(
    "$mirror/$runtimeRel",
    "$https/$runtimeRel"
)
$modelUrls = @(
    "$mirror/$modelRel",
    "$https/$modelRel"
)
if (-not [string]::IsNullOrWhiteSpace($github)) {
    $runtimeUrls += "$github/$runtimeZipBase"
    $modelUrls += "$github/$modelZipBase"
}

$manifest = [ordered]@{
    schema = 1
    plugin = "asr"
    protocol = 1
    runtime = [ordered]@{
        id = $runtimeId
        version = $runtimeVersion
        platform = "windows-x64"
        entry = "kirami-asr.exe"
        files = $runtimeRequired
        archive = [ordered]@{
            urls = $runtimeUrls
            size = $runtimeSize
            sha256 = $runtimeSha
        }
    }
    models = [ordered]@{
        $modelPack = [ordered]@{
            id = $modelId
            version = $modelVersion
            languages = @("zh", "en")
            chunkMs = 480
            punct = $false
            files = [ordered]@{
                encoder = "encoder.int8.onnx"
                decoder = "decoder.onnx"
                joiner = "joiner.int8.onnx"
                tokens = "tokens.txt"
            }
            license = [ordered]@{
                spdx = "Apache-2.0"
                notice = "X-ASR / sherpa-onnx NOTICE"
            }
            archive = [ordered]@{
                urls = $modelUrls
                size = $modelSize
                sha256 = $modelSha
            }
        }
    }
}

$manifestPath = Join-Path $outDir "asr-manifest.json"
$json = $manifest | ConvertTo-Json -Depth 8
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($manifestPath, $json + [Environment]::NewLine, $utf8NoBom)

Write-Host "runtime zip: $runtimeZip" -ForegroundColor Green
Write-Host "  size=$runtimeSize sha256=$runtimeSha"
Write-Host "model zip:   $modelZip" -ForegroundColor Green
Write-Host "  size=$modelSize sha256=$modelSha"
Write-Host "manifest:    $manifestPath" -ForegroundColor Green
Write-Host "package_kirami_asr OK (no upload performed)" -ForegroundColor Green
