# Verifies the built NSIS installer archive without executing it (Windows PowerShell 5.1 compatible).
#
# Checks performed:
#   1. release/SHA256SUMS.txt matches the actual SHA-256 of the built installer EXE.
#   2. Unpacks the NSIS EXE with 7z into a unique temporary directory (always cleaned up).
#   3. Confirms installer scripts (install.ps1, uninstall.ps1, module_transaction.ps1)
#      and bundled license/notice files match their sources byte-for-byte.
#   4. Confirms payload/PIME-2.0.0-beta6-setup.exe and the extracted
#      payload/overlay/python/input_methods/fast_bopomofo tree match their sources
#      (handling 7z extraction variations for NSIS $PLUGINSDIR).
[CmdletBinding()]
param(
    [string]$InstallerPath = "",
    [string]$Sha256SumsPath = "",
    [string]$SevenZipPath = ""
)

$ErrorActionPreference = "Stop"

$projectRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "..")).TrimEnd("\")
$imeJsonPath = Join-Path $projectRoot "pime_module\ime.json"
if (-not (Test-Path -LiteralPath $imeJsonPath -PathType Leaf)) {
    throw "Missing source version manifest: $imeJsonPath"
}
$version = [string]([IO.File]::ReadAllText($imeJsonPath, [Text.Encoding]::UTF8) | ConvertFrom-Json).version
if ($version -notmatch '^\d+\.\d+\.\d+$') {
    throw "Invalid product version in pime_module/ime.json: '$version'"
}

if (-not $InstallerPath) {
    $InstallerPath = Join-Path $projectRoot "release\FastBopomofo-Setup-$version.exe"
}
if (-not $Sha256SumsPath) {
    $Sha256SumsPath = Join-Path $projectRoot "release\SHA256SUMS.txt"
}
$resolvedInstaller = [IO.Path]::GetFullPath($InstallerPath)
$resolvedSums = [IO.Path]::GetFullPath($Sha256SumsPath)

function Get-Sha256Hex {
    param([Parameter(Mandatory = $true)][string]$Path)
    $sha256 = [Security.Cryptography.SHA256]::Create()
    $stream = [IO.File]::OpenRead($Path)
    try {
        $bytes = $sha256.ComputeHash($stream)
        return [BitConverter]::ToString($bytes).Replace("-", "").ToLowerInvariant()
    }
    finally {
        $stream.Dispose()
        $sha256.Dispose()
    }
}

function Get-TreeManifest {
    param([Parameter(Mandatory = $true)][string]$Root)
    $base = [IO.Path]::GetFullPath($Root).TrimEnd("\")
    $prefixLength = $base.Length + 1
    $map = @{}
    foreach ($file in @(Get-ChildItem -LiteralPath $base -Recurse -File -Force | Sort-Object FullName)) {
        $relative = $file.FullName.Substring($prefixLength).Replace("\", "/")
        $map[$relative] = Get-Sha256Hex -Path $file.FullName
    }
    return $map
}

function Compare-TreeManifest {
    param(
        [Parameter(Mandatory = $true)][hashtable]$Expected,
        [Parameter(Mandatory = $true)][hashtable]$Actual,
        [Parameter(Mandatory = $true)][string]$Label
    )
    $diffs = New-Object System.Collections.Generic.List[string]
    foreach ($key in @($Expected.Keys | Sort-Object)) {
        if (-not $Actual.ContainsKey($key)) {
            $diffs.Add("$Label missing: $key")
        }
        elseif ($Actual[$key] -ne $Expected[$key]) {
            $diffs.Add("$Label hash mismatch: $key")
        }
    }
    foreach ($key in @($Actual.Keys | Sort-Object)) {
        if (-not $Expected.ContainsKey($key)) {
            $diffs.Add("$Label unexpected extra file: $key")
        }
    }
    return $diffs
}

function Resolve-SevenZip {
    param([string]$Requested)
    if ($Requested) {
        if (-not (Test-Path -LiteralPath $Requested -PathType Leaf)) {
            throw "Requested 7z executable not found: $Requested"
        }
        return [IO.Path]::GetFullPath($Requested)
    }
    foreach ($name in @("7z.exe", "7z")) {
        $cmd = Get-Command -Name $name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cmd -and $cmd.Source -and (Test-Path -LiteralPath $cmd.Source -PathType Leaf)) {
            return $cmd.Source
        }
    }
    foreach ($candidate in @(
        (Join-Path $env:ProgramFiles "7-Zip\7z.exe"),
        (Join-Path ${env:ProgramFiles(x86)} "7-Zip\7z.exe")
    )) {
        if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            return $candidate
        }
    }
    throw "7z executable was not found on PATH or standard 7-Zip installation directories."
}

function Assert-FileMatches {
    param(
        [Parameter(Mandatory = $true)][string]$ActualPath,
        [Parameter(Mandatory = $true)][string]$ExpectedPath,
        [Parameter(Mandatory = $true)][string]$Label,
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][System.Collections.Generic.List[string]]$Problems
    )
    if (-not (Test-Path -LiteralPath $ExpectedPath -PathType Leaf)) {
        $Problems.Add("$Label source file missing: $ExpectedPath")
        return
    }
    if (-not (Test-Path -LiteralPath $ActualPath -PathType Leaf)) {
        $Problems.Add("$Label extracted file missing: $ActualPath")
        return
    }
    $expectedHash = Get-Sha256Hex -Path $ExpectedPath
    $actualHash = Get-Sha256Hex -Path $ActualPath
    if ($expectedHash -ne $actualHash) {
        $Problems.Add("$Label hash mismatch (expected $expectedHash, got $actualHash)")
    }
}

$problems = New-Object System.Collections.Generic.List[string]

# --- 1. Validate installer artifact and SHA256SUMS.txt ---
if (-not (Test-Path -LiteralPath $resolvedInstaller -PathType Leaf)) {
    throw "Installer artifact not found: $resolvedInstaller"
}
if (-not (Test-Path -LiteralPath $resolvedSums -PathType Leaf)) {
    throw "SHA256SUMS.txt not found: $resolvedSums"
}

$installerFileName = [IO.Path]::GetFileName($resolvedInstaller)
$actualInstallerHash = Get-Sha256Hex -Path $resolvedInstaller
$sumLines = @([IO.File]::ReadAllLines($resolvedSums, [Text.Encoding]::UTF8) | Where-Object { $_.Trim().Length -gt 0 })
$matchedSumEntries = 0
foreach ($line in $sumLines) {
    if ($line -notmatch '^([0-9a-fA-F]{64})\s+\*?(.+)$') {
        $problems.Add("SHA256SUMS.txt contains malformed entry: $line")
        continue
    }
    $recordedHash = $Matches[1].ToLowerInvariant()
    $recordedName = $Matches[2].Trim()
    if ($recordedName -eq $installerFileName) {
        $matchedSumEntries++
        if ($recordedHash -ne $actualInstallerHash) {
            $problems.Add("SHA256SUMS.txt hash mismatch for $installerFileName (recorded $recordedHash, actual $actualInstallerHash)")
        }
    }
}
if ($matchedSumEntries -eq 0) {
    $problems.Add("SHA256SUMS.txt does not contain an entry for $installerFileName")
}
elseif ($matchedSumEntries -gt 1) {
    $problems.Add("SHA256SUMS.txt contains duplicate entries for $installerFileName ($matchedSumEntries)")
}

# --- 2. Unpack NSIS EXE with 7z into a unique temporary directory ---
$sevenZip = Resolve-SevenZip -Requested $SevenZipPath
$extractRoot = Join-Path ([IO.Path]::GetTempPath()) ("fastbopomofo-verify-installer-" + [Guid]::NewGuid().ToString("N"))

try {
    New-Item -ItemType Directory -Path $extractRoot -Force | Out-Null
    $extractOutput = & $sevenZip "x" "-y" "-o$extractRoot" $resolvedInstaller 2>&1
    if ($LASTEXITCODE -ne 0) {
        $detail = ($extractOutput | Out-String).Trim()
        throw "7z extraction failed with exit code $LASTEXITCODE. $detail"
    }

    # --- 3. Verify root ($INSTDIR) installer scripts and license notices ---
    $instDirChecks = @(
        @{ Name = "install.ps1"; Source = (Join-Path $projectRoot "installer\install.ps1") },
        @{ Name = "uninstall.ps1"; Source = (Join-Path $projectRoot "installer\uninstall.ps1") },
        @{ Name = "module_transaction.ps1"; Source = (Join-Path $projectRoot "installer\module_transaction.ps1") },
        @{ Name = "update_tasks.ps1"; Source = (Join-Path $projectRoot "control_panel\update_tasks.ps1") },
        @{ Name = "THIRD_PARTY_NOTICES.txt"; Source = (Join-Path $projectRoot "release-staging\THIRD_PARTY_NOTICES.txt") },
        @{ Name = "PIME-LICENSE.txt"; Source = (Join-Path $projectRoot "release-staging\PIME-LICENSE.txt") },
        @{ Name = "libchewing-COPYING.txt"; Source = (Join-Path $projectRoot "release-staging\libchewing-COPYING.txt") },
        @{ Name = "rime-essay-LICENSE.txt"; Source = (Join-Path $projectRoot "release-staging\rime-essay-LICENSE.txt") },
        @{ Name = "MOE-OPEN-DATA-NOTICE.txt"; Source = (Join-Path $projectRoot "release-staging\MOE-OPEN-DATA-NOTICE.txt") },
        @{ Name = "McBopomofo-LICENSE.txt"; Source = (Join-Path $projectRoot "release-staging\McBopomofo-LICENSE.txt") },
        @{ Name = "libchewing-data-CC-BY-4.0.txt"; Source = (Join-Path $projectRoot "release-staging\libchewing-data-CC-BY-4.0.txt") }
    )
    foreach ($item in $instDirChecks) {
        $extractedPath = Join-Path $extractRoot $item.Name
        Assert-FileMatches -ActualPath $extractedPath -ExpectedPath $item.Source -Label ("INSTDIR/" + $item.Name) -Problems $problems
    }

    # Cross-check repo-tracked notice and license sources directly against extracted files.
    $repoLicenseChecks = @(
        @{ Name = "THIRD_PARTY_NOTICES.txt"; Source = (Join-Path $projectRoot "THIRD_PARTY_NOTICES.txt") },
        @{ Name = "rime-essay-LICENSE.txt"; Source = (Join-Path $projectRoot "licenses\rime-essay-LICENSE.txt") },
        @{ Name = "MOE-OPEN-DATA-NOTICE.txt"; Source = (Join-Path $projectRoot "licenses\MOE-OPEN-DATA-NOTICE.txt") },
        @{ Name = "McBopomofo-LICENSE.txt"; Source = (Join-Path $projectRoot "licenses\McBopomofo-LICENSE.txt") },
        @{ Name = "libchewing-data-CC-BY-4.0.txt"; Source = (Join-Path $projectRoot "licenses\libchewing-data-CC-BY-4.0.txt") }
    )
    foreach ($item in $repoLicenseChecks) {
        $extractedPath = Join-Path $extractRoot $item.Name
        Assert-FileMatches -ActualPath $extractedPath -ExpectedPath $item.Source -Label ("repo-license/" + $item.Name) -Problems $problems
    }

    # --- 4. Locate payload directory (supporting NSIS $PLUGINSDIR extraction variations) ---
    $payloadCandidates = New-Object System.Collections.Generic.List[string]
    $directPluginsPayload = Join-Path (Join-Path $extractRoot '$PLUGINSDIR') "payload"
    if (Test-Path -LiteralPath (Join-Path $directPluginsPayload "overlay\python\input_methods\fast_bopomofo") -PathType Container) {
        $payloadCandidates.Add([IO.Path]::GetFullPath($directPluginsPayload))
    }
    else {
        foreach ($dir in @(Get-ChildItem -LiteralPath $extractRoot -Directory -Recurse -Force -Filter "payload")) {
            if (Test-Path -LiteralPath (Join-Path $dir.FullName "overlay\python\input_methods\fast_bopomofo") -PathType Container) {
                $payloadCandidates.Add([IO.Path]::GetFullPath($dir.FullName))
            }
        }
    }

    if ($payloadCandidates.Count -ne 1) {
        $topEntries = @((Get-ChildItem -LiteralPath $extractRoot -Force | Sort-Object Name).Name) -join ", "
        $problems.Add("expected exactly 1 extracted payload directory containing overlay/python/input_methods/fast_bopomofo, found $($payloadCandidates.Count) (top-level entries: $topEntries)")
    }
    else {
        $payloadRoot = $payloadCandidates[0]

        # Bundled PIME installer
        Assert-FileMatches `
            -ActualPath (Join-Path $payloadRoot "PIME-2.0.0-beta6-setup.exe") `
            -ExpectedPath (Join-Path $projectRoot "vendor\PIME-2.0.0-beta6-setup.exe") `
            -Label "payload/PIME-2.0.0-beta6-setup.exe" `
            -Problems $problems

        # Full overlay tree parity
        $sourceOverlayRoot = Join-Path $projectRoot "dist\PIME-overlay"
        $extractedOverlayRoot = Join-Path $payloadRoot "overlay"
        if (-not (Test-Path -LiteralPath $sourceOverlayRoot -PathType Container)) {
            $problems.Add("source overlay directory missing: $sourceOverlayRoot")
        }
        elseif (-not (Test-Path -LiteralPath $extractedOverlayRoot -PathType Container)) {
            $problems.Add("extracted payload/overlay directory missing")
        }
        else {
            $sourceOverlayManifest = Get-TreeManifest -Root $sourceOverlayRoot
            $extractedOverlayManifest = Get-TreeManifest -Root $extractedOverlayRoot
            foreach ($diff in (Compare-TreeManifest -Expected $sourceOverlayManifest -Actual $extractedOverlayManifest -Label "payload/overlay")) {
                $problems.Add($diff)
            }
        }

        # Explicit fast_bopomofo module tree parity and version check
        $sourceModuleRoot = Join-Path $projectRoot "dist\PIME-overlay\python\input_methods\fast_bopomofo"
        $extractedModuleRoot = Join-Path $payloadRoot "overlay\python\input_methods\fast_bopomofo"
        if (-not (Test-Path -LiteralPath $sourceModuleRoot -PathType Container)) {
            $problems.Add("source module directory missing: $sourceModuleRoot")
        }
        else {
            $sourceModuleManifest = Get-TreeManifest -Root $sourceModuleRoot
            $extractedModuleManifest = Get-TreeManifest -Root $extractedModuleRoot
            foreach ($diff in (Compare-TreeManifest -Expected $sourceModuleManifest -Actual $extractedModuleManifest -Label "payload/overlay/python/input_methods/fast_bopomofo")) {
                $problems.Add($diff)
            }
        }

        $extractedImeJson = Join-Path $extractedModuleRoot "ime.json"
        Assert-FileMatches -ActualPath (Join-Path $extractedModuleRoot 'keyboard.ico') -ExpectedPath (Join-Path $projectRoot 'pime_module/keyboard.ico') -Label 'payload fast_bopomofo/keyboard.ico' -Problems $problems
        Assert-FileMatches -ActualPath (Join-Path $extractedModuleRoot 'icon.ico') -ExpectedPath (Join-Path $projectRoot 'pime_module/icon.ico') -Label 'payload fast_bopomofo/icon.ico' -Problems $problems
        Assert-FileMatches -ActualPath $extractedImeJson -ExpectedPath $imeJsonPath -Label "payload fast_bopomofo/ime.json" -Problems $problems
        if (Test-Path -LiteralPath $extractedImeJson -PathType Leaf) {
            $extractedVersion = [string]([IO.File]::ReadAllText($extractedImeJson, [Text.Encoding]::UTF8) | ConvertFrom-Json).version
            if ($extractedVersion -ne $version) {
                $problems.Add("extracted ime.json version mismatch: expected '$version', got '$extractedVersion'")
            }
        }
    }
}
finally {
    if (Test-Path -LiteralPath $extractRoot) {
        Remove-Item -LiteralPath $extractRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

if ($problems.Count -gt 0) {
    throw ("Installer package verification failed:`n  " + ($problems -join "`n  "))
}

Write-Output "PASS: installer archive $installerFileName matches SHA256SUMS.txt, scripts, licenses, vendor PIME installer, and payload/overlay/python/input_methods/fast_bopomofo ($version)"
