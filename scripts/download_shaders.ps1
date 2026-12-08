param([switch]$Force)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$projectRoot = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path -LiteralPath (Join-Path $projectRoot 'pubspec.yaml'))) {
    throw 'Run this script from a Flutter Kirami checkout.'
}
$shaderRoot = Join-Path $projectRoot 'assets\shaders'
$tempParent = [IO.Path]::GetTempPath()
if (-not (Test-Path -LiteralPath $tempParent)) { throw 'Temporary directory is unavailable.' }
$tempRoot = Join-Path $tempParent ('bilipure-shaders-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tempRoot | Out-Null
$manifest = @()
$expectedHashes = @{
    'Anime4K_Clamp_Highlights.glsl' = '8c5fb67c76bed3021f8a27b050c3b97a6ac1b284f9ce91c04189015c354c0217'
    'Anime4K_Restore_CNN_M.glsl' = '67ea3ed26539e8de3b7d307688535d2ff17e8d147e11dda0247da7770dbecf41'
    'Anime4K_Upscale_CNN_x2_M.glsl' = '716e02098a68f0d648761f2b96b4dd139e1cb09b174bb369fca3aa34328fff7e'
    'Anime4K_Restore_CNN_VL.glsl' = '35036722733305cd4d4e57660b883bbe2569ba2914033c254327107d7b77e35e'
    'Anime4K_Upscale_CNN_x2_VL.glsl' = '5638fe31c37c151a3443fea3451a3ef91af073f4dbb9615f6c0d1e29db11493d'
    'Anime4K_AutoDownscalePre_x2.glsl' = '9141668ced0b26512253e6396e805820716f35b57c92950d9da489f8b96a7ba4'
    'Anime4K_AutoDownscalePre_x4.glsl' = 'dadb7b713cfa1d810c55b5deff616072f3390e546fed1e6a54f80ea555f7b95d'
    'FSR.glsl' = '56d8597fc6b7bf6d13f8c3b2bdf1cdc43b06175d51746aab44cf1dca16929b9e'
    'CAS-scaled.glsl' = 'fe678abb821e72f839f3f3a6af0105c543a1a9d9ae6c927185cfd400cebab217'
    'FSRCNNX_x2_8-0-4-1.glsl' = 'e800dbc5c1c95185cc82216c597724533ff5f2880179f256eef600f03e8dc2ae'
    'FSRCNNX_x2_16-0-4-1.glsl' = 'd5a24a271e5d9a3f7f7a053b150c460a44c25b3cf7f770857d57cc3a2e1c9965'
}

function Download-File([string]$Source, [string]$Destination) {
    & curl.exe --fail --location --silent --show-error --connect-timeout 15 --max-time 90 --output $Destination $Source
    if ($LASTEXITCODE -ne 0) { throw "Download failed ($LASTEXITCODE): $Source" }
}

function Save-Shader([string]$Source, [string]$Destination, [string]$LocalSource = '') {
    $target = Join-Path $shaderRoot $Destination
    $parent = Split-Path -Parent $target
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    if ($Force -or -not (Test-Path -LiteralPath $target)) {
        $staged = Join-Path $tempRoot ([IO.Path]::GetFileName($Destination))
        if ($LocalSource) { Copy-Item -LiteralPath $LocalSource -Destination $staged }
        else { Download-File $Source $staged }
        $content = [IO.File]::ReadAllText($staged)
        if ($content.Length -lt 1000 -or $content -notmatch '(?m)^//!HOOK ' -or $content -notmatch 'vec4\s+hook\s*\(') {
            throw "Invalid mpv shader downloaded from $Source"
        }
        $stagedHash = (Get-FileHash -LiteralPath $staged -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($stagedHash -ne $expectedHashes[[IO.Path]::GetFileName($Destination)]) {
            throw "Shader checksum mismatch: $Destination"
        }
        Move-Item -LiteralPath $staged -Destination $target -Force
    }
    $content = [IO.File]::ReadAllText($target)
    if ($content -notmatch '(?m)^//!HOOK ' -or $content -notmatch 'vec4\s+hook\s*\(') {
        throw "Invalid existing shader: $target. Use -Force to download again."
    }
    $hash = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($hash -ne $expectedHashes[[IO.Path]::GetFileName($Destination)]) {
        throw "Existing shader checksum mismatch: $Destination. Use -Force to restore it."
    }
    Write-Host "$Destination  SHA256=$hash"
    return [ordered]@{ file = $Destination.Replace('\', '/'); source = $Source; sha256 = $hash }
}

try {
    $animeUrl = 'https://github.com/bloc97/Anime4K/releases/download/v4.0.1/Anime4K_v4.0.zip'
    $animeNames = @(
        'Anime4K_Clamp_Highlights.glsl',
        'Anime4K_Restore_CNN_M.glsl',
        'Anime4K_Upscale_CNN_x2_M.glsl',
        'Anime4K_Restore_CNN_VL.glsl',
        'Anime4K_Upscale_CNN_x2_VL.glsl',
        'Anime4K_AutoDownscalePre_x2.glsl',
        'Anime4K_AutoDownscalePre_x4.glsl'
    )
    $missingAnime = @($animeNames | Where-Object { -not (Test-Path -LiteralPath (Join-Path $shaderRoot "anime\$_")) })
    if ($Force -or $missingAnime.Count -gt 0) {
        $zip = Join-Path $tempRoot 'Anime4K.zip'
        Download-File $animeUrl $zip
        Expand-Archive -LiteralPath $zip -DestinationPath (Join-Path $tempRoot 'anime')
    }
    foreach ($name in $animeNames) {
        $sourceFile = ''
        if ($Force -or $missingAnime -contains $name) {
            $matches = @(Get-ChildItem -LiteralPath (Join-Path $tempRoot 'anime') -Filter $name -File -Recurse)
            if ($matches.Count -ne 1) { throw "Expected one $name in the official Anime4K archive." }
            $sourceFile = $matches[0].FullName
        }
        $manifest += Save-Shader $animeUrl "anime\$name" $sourceFile
    }
    $manifest += Save-Shader 'https://gist.githubusercontent.com/agyild/82219c545228d70c5604f865ce0b0ce5/raw/f1794d720013ccd9c5c86a0f20fddd71e0375f94/FSR.glsl' 'video\FSR.glsl'
    # The plan's mpv-prescalers URL is 404. This is the same author's original CAS port.
    $manifest += Save-Shader 'https://gist.githubusercontent.com/agyild/bbb4e58298b2f86aa24da3032a0d2ee6/raw/90897bf9bbec2a22eb719874ea278d436c650ec1/CAS-scaled.glsl' 'video\CAS-scaled.glsl'
    $manifest += Save-Shader 'https://github.com/igv/FSRCNN-TensorFlow/releases/download/1.1/FSRCNNX_x2_8-0-4-1.glsl' 'video\FSRCNNX_x2_8-0-4-1.glsl'
    $manifest += Save-Shader 'https://github.com/igv/FSRCNN-TensorFlow/releases/download/1.1/FSRCNNX_x2_16-0-4-1.glsl' 'video\FSRCNNX_x2_16-0-4-1.glsl'
    $json = ConvertTo-Json -InputObject @($manifest) -Depth 4
    [IO.File]::WriteAllText((Join-Path $shaderRoot 'manifest.json'), $json + "`n", (New-Object Text.UTF8Encoding($false)))
    $licenseRoot = Join-Path $projectRoot 'assets\licenses'
    if (-not (Test-Path -LiteralPath $licenseRoot)) { New-Item -ItemType Directory -Path $licenseRoot | Out-Null }
    foreach ($license in @('lgpl-3.0', 'gpl-3.0')) {
        $destination = Join-Path $licenseRoot "$license.txt"
        if ($Force -or -not (Test-Path -LiteralPath $destination)) {
            $staged = Join-Path $tempRoot "$license.txt"
            Download-File "https://www.gnu.org/licenses/$license.txt" $staged
            if ([IO.File]::ReadAllText($staged) -notmatch 'GNU .*GENERAL PUBLIC LICENSE') { throw 'Invalid GNU license text.' }
            Move-Item -LiteralPath $staged -Destination $destination -Force
        }
    }
    Write-Host 'All shader assets are available.'
}
finally {
    if (Test-Path -LiteralPath $tempRoot) { Remove-Item -LiteralPath $tempRoot -Recurse -Force }
}
