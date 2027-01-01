param(
    [ValidateSet("x86", "x64")]
    [string]$Architecture = "x64",
    [ValidateSet("Debug", "Release")]
    [string]$Configuration = "Release",
    [string]$OutputDirectory = ""
)

$ErrorActionPreference = "Stop"
$helperRoot = $PSScriptRoot

function Find-VsInstallations {
    param(
        [string]$VersionRange = ""
    )

    $vswhereCandidates = @()
    if (${env:ProgramFiles(x86)}) {
        $vswhereCandidates += (Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe")
    }
    if ($env:ProgramFiles) {
        $vswhereCandidates += (Join-Path $env:ProgramFiles "Microsoft Visual Studio\Installer\vswhere.exe")
    }
    $vswhere = $vswhereCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $vswhere) {
        return @()
    }

    $vswhereArgs = @(
        "-products", "*",
        "-requires", "Microsoft.VisualStudio.Component.VC.Tools.x86.x64",
        "-format", "json"
    )
    if ($VersionRange) {
        $vswhereArgs += @("-version", $VersionRange)
    }

    $raw = (& $vswhere @vswhereArgs | Out-String)
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($raw)) {
        return @()
    }

    $parsed = $raw | ConvertFrom-Json
    if ($null -eq $parsed) {
        return @()
    }
    return @($parsed)
}

function Resolve-BundledCMake {
    param(
        [string]$InstallPath
    )

    if (-not $InstallPath) {
        return $null
    }
    $candidate = Join-Path $InstallPath "Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe"
    if (Test-Path -LiteralPath $candidate) {
        return $candidate
    }
    return $null
}

function Resolve-PathCMake {
    if ($env:CMAKE_BIN -and (Test-Path -LiteralPath $env:CMAKE_BIN)) {
        return $env:CMAKE_BIN
    }
    $cmd = Get-Command cmake -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source -and (Test-Path -LiteralPath $cmd.Source)) {
        return $cmd.Source
    }
    return $null
}

function Resolve-CMakeToolchain {
    $pathCMake = Resolve-PathCMake

    # Prefer Visual Studio 2022 (Community/Professional/Enterprise/BuildTools).
    $vs2022List = Find-VsInstallations -VersionRange "[17.0,18.0)"
    foreach ($vs in $vs2022List) {
        $bundled = Resolve-BundledCMake -InstallPath $vs.installationPath
        if ($bundled) {
            return [pscustomobject]@{
                CMake     = $bundled
                Generator = "Visual Studio 17 2022"
            }
        }
    }
    if ($vs2022List.Count -gt 0 -and $pathCMake) {
        return [pscustomobject]@{
            CMake     = $pathCMake
            Generator = "Visual Studio 17 2022"
        }
    }

    # Check any other Visual Studio installation with C++ tools (e.g. CI images).
    $otherVsList = Find-VsInstallations | Sort-Object {
        try { [version]$_.installationVersion } catch { [version]"0.0" }
    } -Descending
    foreach ($vs in $otherVsList) {
        $major = 0
        try { $major = ([version]$vs.installationVersion).Major } catch { $major = 0 }
        $generator = switch ($major) {
            16 { "Visual Studio 16 2019" }
            default { "" }
        }
        $bundled = Resolve-BundledCMake -InstallPath $vs.installationPath
        if ($bundled) {
            return [pscustomobject]@{
                CMake     = $bundled
                Generator = $generator
            }
        }
        if ($pathCMake) {
            return [pscustomobject]@{
                CMake     = $pathCMake
                Generator = $generator
            }
        }
    }

    # Fall back to CMake on PATH (for CI or standalone toolchains).
    if ($pathCMake) {
        return [pscustomobject]@{
            CMake     = $pathCMake
            Generator = ""
        }
    }

    throw ("CMake with Visual Studio C++ build tools was not found. " +
        "Install Visual Studio 2022 (or Build Tools 2022) with C++ Desktop Development " +
        "and CMake tools, or ensure cmake.exe is available on PATH / CMAKE_BIN.")
}

$toolchain = Resolve-CMakeToolchain
$tempBase = [IO.Path]::GetTempPath()
$temporaryRoot = Join-Path $tempBase ("FastBopomofoHelper-" + [Guid]::NewGuid().ToString("N"))
$resolvedTemp = [IO.Path]::GetFullPath($tempBase).TrimEnd("\")
$resolvedBuild = [IO.Path]::GetFullPath($temporaryRoot).TrimEnd("\")
if (-not $resolvedBuild.StartsWith($resolvedTemp + "\", [StringComparison]::OrdinalIgnoreCase)) {
    throw "Refusing to build outside the temporary directory."
}

$platform = if ($Architecture -eq "x86") { "Win32" } else { "x64" }
$outputRoot = if ($OutputDirectory) {
    $OutputDirectory
} else {
    Join-Path $helperRoot "bin\$Architecture"
}

$previousLocation = Get-Location
try {
    New-Item -ItemType Directory -Path $resolvedBuild -Force | Out-Null

    $configureArgs = @("-S", $helperRoot, "-B", $resolvedBuild)
    if ($toolchain.Generator) {
        $configureArgs += @("-G", $toolchain.Generator, "-A", $platform)
    }

    & $toolchain.CMake @configureArgs | Out-Host
    $configureExit = $LASTEXITCODE
    if ($configureExit -ne 0) {
        throw "CMake configuration failed (exit code $configureExit)."
    }

    & $toolchain.CMake --build $resolvedBuild --config $Configuration | Out-Host
    $buildExit = $LASTEXITCODE
    if ($buildExit -ne 0) {
        throw "CMake build failed (exit code $buildExit)."
    }

    $candidates = @(
        (Join-Path $resolvedBuild "$Configuration\FastBopomofoCandidateUI.exe"),
        (Join-Path $resolvedBuild "FastBopomofoCandidateUI.exe")
    )
    $built = $candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $built) {
        throw "The helper executable was not produced under: $resolvedBuild"
    }

    New-Item -ItemType Directory -Path $outputRoot -Force | Out-Null
    $destination = Join-Path $outputRoot "FastBopomofoCandidateUI.exe"
    Copy-Item -LiteralPath $built -Destination $destination -Force
    Write-Output $destination
}
finally {
    Set-Location -LiteralPath $previousLocation.Path
    if (Test-Path -LiteralPath $resolvedBuild) {
        Remove-Item -LiteralPath $resolvedBuild -Recurse -Force
    }
}
