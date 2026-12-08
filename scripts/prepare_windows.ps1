param([switch]$PrepareNuget)

# Equivalent directory links for Windows accounts without symlink privileges.
# Run after pub get if Flutter reports ERROR_PRIVILEGE_NOT_HELD.
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$pluginsFile = Join-Path $projectRoot '.flutter-plugins-dependencies'
if (-not (Test-Path -LiteralPath $pluginsFile)) { throw 'Run flutter pub get first.' }
$plugins = [IO.File]::ReadAllText($pluginsFile) | ConvertFrom-Json
$windowsRoot = Join-Path $projectRoot 'windows'
if (-not (Test-Path -LiteralPath $windowsRoot)) { throw 'Windows runner is missing.' }
$linkRoot = Join-Path $windowsRoot 'flutter\ephemeral\.plugin_symlinks'
New-Item -ItemType Directory -Path $linkRoot -Force | Out-Null
foreach ($plugin in $plugins.plugins.windows) {
    $target = $plugin.path.TrimEnd('\')
    if (-not (Test-Path -LiteralPath $target)) { throw "Missing plugin cache: $($plugin.name)" }
    $link = Join-Path $linkRoot $plugin.name
    if (Test-Path -LiteralPath $link) {
        $item = Get-Item -LiteralPath $link -Force
        if (-not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Expected a link: $link" }
        if ([IO.Path]::GetFullPath($item.Target[0]).TrimEnd('\') -ne [IO.Path]::GetFullPath($target).TrimEnd('\')) {
            throw "Stale plugin link: $link. Run flutter clean and flutter pub get."
        }
    }
    else { New-Item -ItemType Junction -Path $link -Target $target | Out-Null }
    Write-Host "Plugin directory link ready: $($plugin.name)"
}

if ($PrepareNuget) {
    # webview_windows 0.4.0 adds a build target that downloads two NuGet
    # packages. On some Windows 11 installations NuGet cannot lock its config
    # file, so download the official package archives directly and make that
    # target a no-op after the files are prepared.
    $toolRoot = Join-Path $projectRoot '.dart_tool\bilipure-tools'
    New-Item -ItemType Directory -Path $toolRoot -Force | Out-Null
    $noopNuget = Join-Path $toolRoot 'nuget-noop.exe'
    $tempParent = [IO.Path]::GetTempPath()
    if (-not (Test-Path -LiteralPath $tempParent -PathType Container)) { throw 'Temporary directory is unavailable.' }
    $packageRoot = Join-Path $projectRoot 'build\windows\x64\packages'
    New-Item -ItemType Directory -Path $packageRoot -Force | Out-Null
    $packages = @(
        [pscustomobject]@{ Id = 'Microsoft.Windows.ImplementationLibrary'; Version = '1.0.220914.1'; Url = 'https://api.nuget.org/v3-flatcontainer/microsoft.windows.implementationlibrary/1.0.220914.1/microsoft.windows.implementationlibrary.1.0.220914.1.nupkg'; Required = 'build\native\Microsoft.Windows.ImplementationLibrary.targets' },
        [pscustomobject]@{ Id = 'Microsoft.Web.WebView2'; Version = '1.0.1210.39'; Url = 'https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/1.0.1210.39/microsoft.web.webview2.1.0.1210.39.nupkg'; Required = 'build\native\Microsoft.Web.WebView2.targets' }
    )
    foreach ($package in $packages) {
        $packageDir = Join-Path $packageRoot $package.Id
        $requiredFile = Join-Path $packageDir $package.Required
        if (Test-Path -LiteralPath $requiredFile -PathType Leaf) { continue }
        if (Test-Path -LiteralPath $packageDir) { Remove-Item -LiteralPath $packageDir -Recurse -Force }
        $archive = Join-Path $tempParent "$($package.Id).$($package.Version).zip"
        $expanded = Join-Path $tempParent "$($package.Id).$($package.Version)-expanded"
        if (Test-Path -LiteralPath $expanded) { Remove-Item -LiteralPath $expanded -Recurse -Force }
        & curl.exe --fail --location --show-error --connect-timeout 15 --max-time 180 --output $archive $package.Url
        if ($LASTEXITCODE -ne 0) { throw "Unable to download NuGet package: $($package.Id)" }
        Expand-Archive -LiteralPath $archive -DestinationPath $expanded
        Move-Item -LiteralPath $expanded -Destination $packageDir
        Remove-Item -LiteralPath $archive -Force
        if (-not (Test-Path -LiteralPath $requiredFile -PathType Leaf)) { throw "NuGet package is incomplete: $($package.Id)" }
    }
    if (-not (Test-Path -LiteralPath $noopNuget)) {
        Add-Type -TypeDefinition 'using System; public static class BiliPureNuGetNoop { public static int Main(string[] args) { return 0; } }' -OutputAssembly $noopNuget -OutputType ConsoleApplication
    }
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    $vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.CMake.Project -property installationPath
    if (-not $vs) { throw 'Visual Studio CMake tools are missing.' }
    $cmake = Join-Path $vs 'Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe'
    $buildRoot = Join-Path $projectRoot 'build\windows\x64'
    & $cmake -S $windowsRoot -B $buildRoot -G 'Visual Studio 17 2022' -A x64 '-DFLUTTER_TARGET_PLATFORM=windows-x64' "-DNUGET=$($noopNuget.Replace('\', '/'))"
    if ($LASTEXITCODE -ne 0) { throw 'Windows CMake preparation failed.' }
}
