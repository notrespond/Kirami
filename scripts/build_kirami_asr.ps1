# Builds the standalone kirami-asr sidecar executable and copies the minimal
# sherpa-onnx CPU runtime DLLs next to it. The output stays under
# build\kirami-asr and is never installed into the Flutter runner Release dir.
#
# This script is deliberately ASCII-only: Windows PowerShell 5.1 reads
# BOM-less UTF-8 scripts using the system ANSI code page.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File scripts\build_kirami_asr.ps1

param(
    [string]$DepsDir = "",
    [string]$BuildDir = "",
    [string]$Config = "Release"
)

$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path -LiteralPath (Join-Path $root "pubspec.yaml"))) {
    throw "Run this script from a Kirami checkout."
}
if ([string]::IsNullOrWhiteSpace($DepsDir)) {
    $depsDir = Join-Path $root "build\kirami-asr-deps"
} elseif (-not [IO.Path]::IsPathRooted($DepsDir)) {
    $depsDir = Join-Path $root $DepsDir
}
if ([string]::IsNullOrWhiteSpace($BuildDir)) {
    $buildDir = Join-Path $root "build\kirami-asr"
} elseif (-not [IO.Path]::IsPathRooted($BuildDir)) {
    $buildDir = Join-Path $root $BuildDir
}
$depsDir = [IO.Path]::GetFullPath($depsDir)
$buildDir = [IO.Path]::GetFullPath($buildDir)

$sherpaRoot = Join-Path $depsDir "sherpa-onnx-v2.0.4-win-x64-shared-MT-Release-no-tts"
if (-not (Test-Path -LiteralPath (Join-Path $sherpaRoot "include\sherpa-onnx\c-api\c-api.h"))) {
    throw "sherpa-onnx runtime not prepared. Run scripts\prepare_kirami_asr.ps1 first."
}

$cmake = $null
$cmd = Get-Command cmake.exe -ErrorAction SilentlyContinue
if ($cmd) { $cmake = $cmd.Source }
if (-not $cmake) {
    $candidates = @()
    $vswhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
    if (Test-Path -LiteralPath $vswhere) {
        $installPath = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
        if ($installPath) {
            $candidates += (Join-Path $installPath "Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe")
        }
    }
    if (${env:ProgramFiles(x86)}) {
        $candidates += (Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\2022\BuildTools\Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe")
        $candidates += (Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\2022\Community\Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe")
    }
    $cmake = $candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
}
if (-not $cmake) {
    throw "cmake.exe was not found. Install Visual Studio 2022 C++ tools or add CMake to PATH."
}

$sourceDir = Join-Path $root "tools\kirami-asr"
Write-Host "configure: $sourceDir -> $buildDir" -ForegroundColor Cyan
& $cmake -S $sourceDir -B $buildDir -G "Visual Studio 17 2022" -A x64 "-DSHERPA_ONNX_ROOT=$sherpaRoot"
if ($LASTEXITCODE -ne 0) { throw "cmake configure failed ($LASTEXITCODE)" }

Write-Host "build: $Config" -ForegroundColor Cyan
& $cmake --build $buildDir --config $Config -- /v:minimal
if ($LASTEXITCODE -ne 0) { throw "cmake build failed ($LASTEXITCODE)" }

$outDir = Join-Path $buildDir $Config
$required = @(
    "kirami-asr.exe",
    "sherpa-onnx-c-api.dll",
    "onnxruntime.dll",
    "onnxruntime_providers_shared.dll"
)
foreach ($name in $required) {
    $p = Join-Path $outDir $name
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) {
        throw "build output missing: $p"
    }
}
Write-Host "build_kirami_asr OK: $outDir" -ForegroundColor Green
