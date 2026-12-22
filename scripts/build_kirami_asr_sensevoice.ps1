# Builds the standalone kirami-asr-sensevoice sidecar executable (ggml-vulkan
# + static ggml CPU fallback + FSMN-VAD). The output stays under
# build\kirami-asr-sensevoice and is never copied into the Flutter Release dir.
#
# Compile-time requirement: LunarG Vulkan SDK (VULKAN_SDK / glslc.exe).
# Runtime requirement: only the OS/driver-provided vulkan-1.dll.
#
# This script is deliberately ASCII-only: Windows PowerShell 5.1 reads
# BOM-less UTF-8 scripts using the system ANSI code page.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File scripts\build_kirami_asr_sensevoice.ps1

param(
    [string]$LlamaCppRoot = "",
    [string]$BuildDir = "",
    [string]$Config = "Release",
    [switch]$CpuOnly
)

$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path -LiteralPath (Join-Path $root "pubspec.yaml"))) {
    throw "Run this script from a Kirami checkout."
}
if ([string]::IsNullOrWhiteSpace($LlamaCppRoot)) {
    $llamaRoot = Join-Path $root "build\sensevoice-deps\llama.cpp"
} elseif (-not [IO.Path]::IsPathRooted($LlamaCppRoot)) {
    $llamaRoot = Join-Path $root $LlamaCppRoot
} else {
    $llamaRoot = $LlamaCppRoot
}
if ([string]::IsNullOrWhiteSpace($BuildDir)) {
    $buildDir = Join-Path $root "build\kirami-asr-sensevoice"
} elseif (-not [IO.Path]::IsPathRooted($BuildDir)) {
    $buildDir = Join-Path $root $BuildDir
}
$llamaRoot = [IO.Path]::GetFullPath($llamaRoot)
$buildDir = [IO.Path]::GetFullPath($buildDir)

if (-not (Test-Path -LiteralPath (Join-Path $llamaRoot "ggml\CMakeLists.txt"))) {
    throw "llama.cpp sources missing at $llamaRoot (pinned commit 803b7fcae893e9caaee3921779628fef83ac0965)."
}

$useVulkan = -not $CpuOnly
if ($useVulkan) {
    if ([string]::IsNullOrWhiteSpace($env:VULKAN_SDK) -or -not (Test-Path -LiteralPath $env:VULKAN_SDK)) {
        $sdkCandidate = Get-ChildItem "C:\VulkanSDK" -Directory -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending |
            Select-Object -First 1
        if ($sdkCandidate) {
            $env:VULKAN_SDK = $sdkCandidate.FullName
            $binDir = Join-Path $sdkCandidate.FullName "Bin"
            if (Test-Path -LiteralPath $binDir) {
                $env:PATH = "$binDir;$env:PATH"
            }
        }
    }
    if ([string]::IsNullOrWhiteSpace($env:VULKAN_SDK) -or -not (Test-Path -LiteralPath (Join-Path $env:VULKAN_SDK "Bin\glslc.exe"))) {
        throw "Vulkan SDK (with Bin\glslc.exe) not found. Install KhronosGroup.VulkanSDK or pass -CpuOnly."
    }
    Write-Host "VULKAN_SDK=$env:VULKAN_SDK" -ForegroundColor Cyan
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

$sourceDir = Join-Path $root "tools\kirami-asr-sensevoice"
$vkFlag = if ($useVulkan) { "ON" } else { "OFF" }
Write-Host "configure: $sourceDir -> $buildDir (VULKAN=$vkFlag)" -ForegroundColor Cyan
& $cmake -S $sourceDir -B $buildDir -G "Visual Studio 17 2022" -A x64 `
    "-DLLAMA_CPP_ROOT=$llamaRoot" `
    "-DKIRAMI_SV_VULKAN=$vkFlag"
if ($LASTEXITCODE -ne 0) { throw "cmake configure failed ($LASTEXITCODE)" }

Write-Host "build: $Config" -ForegroundColor Cyan
& $cmake --build $buildDir --config $Config -- /m /v:minimal
if ($LASTEXITCODE -ne 0) { throw "cmake build failed ($LASTEXITCODE)" }

$exePath = Join-Path (Join-Path $buildDir $Config) "kirami-asr-sensevoice.exe"
if (-not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
    throw "build output missing: $exePath"
}
$size = (Get-Item -LiteralPath $exePath).Length
Write-Host "build_kirami_asr_sensevoice OK: $exePath ($size bytes)" -ForegroundColor Green
