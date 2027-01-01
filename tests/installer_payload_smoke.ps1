# Every script the installer dot-sources must actually ship in the installer.
$ErrorActionPreference = "Stop"

$projectRoot = Split-Path -Parent $PSScriptRoot
$installerRoot = Join-Path $projectRoot "installer"
$nsiPath = Join-Path $installerRoot "FastBopomofo.nsi"
if (-not (Test-Path -LiteralPath $nsiPath -PathType Leaf)) {
    throw "The NSIS script is missing: $nsiPath"
}
$nsi = [IO.File]::ReadAllText($nsiPath, [Text.Encoding]::UTF8)

# What the NSIS script packages into $INSTDIR.
if ($nsi.Contains('RMDir /r "$INSTDIR"') -or $nsi.Contains('IDNO FastBopomofoRemove')) {
    throw 'Cancel must preserve the existing version and uninstall must preserve unrelated files.'
}
$packaged = [System.Collections.Generic.HashSet[string]]::new(
    [System.StringComparer]::OrdinalIgnoreCase)
foreach ($match in [regex]::Matches($nsi, '(?m)^\s*File\s+"([^"]+)"')) {
    $packaged.Add([IO.Path]::GetFileName($match.Groups[1].Value)) | Out-Null
}

# What the entry-point scripts load at run time.
$missing = @()
foreach ($entry in @("install.ps1", "uninstall.ps1")) {
    $entryPath = Join-Path $installerRoot $entry
    if (-not (Test-Path -LiteralPath $entryPath -PathType Leaf)) {
        throw "Installer entry point is missing: $entryPath"
    }
    if (-not $packaged.Contains($entry)) {
        $missing += "$entry (the entry point itself is not packaged)"
    }
    $text = [IO.File]::ReadAllText($entryPath, [Text.Encoding]::UTF8)
    foreach ($match in [regex]::Matches($text, '\.\s*\(Join-Path\s+\$PSScriptRoot\s+"([^"]+)"\)')) {
        $dependency = [IO.Path]::GetFileName($match.Groups[1].Value)
        if (-not (Test-Path -LiteralPath (Join-Path $installerRoot $dependency) -PathType Leaf)) {
            $missing += "$dependency (loaded by $entry, absent from installer\)"
            continue
        }
        if (-not $packaged.Contains($dependency)) {
            $missing += "$dependency (loaded by $entry, not in the NSIS file list)"
        }
    }
}
if ($missing.Count -gt 0) {
    throw ("The installer would ship without these scripts:`n  " + ($missing -join "`n  "))
}

# Legacy unsigned in-process DLL paths and scripts must be completely gone.
$legacyProblems = @()
foreach ($obsolete in @(
    (Join-Path $installerRoot "native_ui_preference.ps1"),
    (Join-Path $installerRoot "restore_signed_text_service.ps1"),
    (Join-Path $installerRoot "SmartPriorityBopomofo.nsi"),
    (Join-Path $PSScriptRoot "native_ui_preference_smoke.ps1"),
    (Join-Path $PSScriptRoot "restore_signed_text_service_smoke.ps1")
)) {
    if (Test-Path -LiteralPath $obsolete) {
        $legacyProblems += "Obsolete file still exists: $obsolete"
    }
}
$forbiddenTokens = @(
    "native_ui_preference.ps1",
    "restore_signed_text_service.ps1",
    "EnableUnsignedNativeUi",
    "DisableUnsignedNativeUi",
    "overlay\native_ui",
    "Resolve-SmartPriorityNativeUiPreference",
    "Test-SmartPriorityNativeUiEligibility",
    "Restore-OriginalPimeTextService"
)
foreach ($checkedPath in @(
    (Join-Path $installerRoot "install.ps1"),
    (Join-Path $installerRoot "uninstall.ps1"),
    (Join-Path $installerRoot "module_transaction.ps1"),
    $nsiPath,
    (Join-Path $projectRoot "install.ps1"),
    (Join-Path $projectRoot "build_release.ps1")
)) {
    $checkedText = [IO.File]::ReadAllText($checkedPath, [Text.Encoding]::UTF8)
    foreach ($token in $forbiddenTokens) {
        if ($checkedText.IndexOf($token, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
            $legacyProblems += "$([IO.Path]::GetFileName($checkedPath)) still references '$token'"
        }
    }
}
if ($legacyProblems.Count -gt 0) {
    throw ("Obsolete unsigned DLL references remain:`n  " + ($legacyProblems -join "`n  "))
}

# Dynamic version wiring in FastBopomofo.nsi and build_release.ps1.
$versionProblems = @()
if ($nsi -notmatch 'pime_module\\ime\.json') {
    $versionProblems += "FastBopomofo.nsi does not read version dynamically from pime_module\ime.json"
}
if ($nsi -notmatch 'OutFile\s+"\.\.\\release\\FastBopomofo-Setup-\$\{PRODUCT_VERSION\}\.exe"') {
    $versionProblems += "FastBopomofo.nsi OutFile does not use FastBopomofo-Setup-`${PRODUCT_VERSION}.exe"
}
if ($nsi -match '0\.9\.0|0\.10\.0') {
    $versionProblems += "FastBopomofo.nsi contains a hardcoded version literal"
}
if ($nsi -match 'PinnedBopomofo') {
    $versionProblems += "FastBopomofo.nsi still references PinnedBopomofo"
}
if ($nsi -notmatch '%APPDATA%\\FastBopomofo') {
    $versionProblems += "FastBopomofo.nsi does not mention %APPDATA%\FastBopomofo"
}
$buildReleaseText = [IO.File]::ReadAllText((Join-Path $projectRoot "build_release.ps1"), [Text.Encoding]::UTF8)
if ($buildReleaseText -notmatch 'installer\\FastBopomofo\.nsi') {
    $versionProblems += "build_release.ps1 does not invoke installer\FastBopomofo.nsi"
}
if ($buildReleaseText -notmatch '/DPRODUCT_VERSION=\$version') {
    $versionProblems += "build_release.ps1 does not pass /DPRODUCT_VERSION=`$version to makensis"
}
if ($buildReleaseText -notmatch 'FastBopomofo-Setup-\$version\.exe') {
    $versionProblems += "build_release.ps1 does not verify FastBopomofo-Setup-`$version.exe dynamically"
}
if ($versionProblems.Count -gt 0) {
    throw ("Dynamic version wiring problems:`n  " + ($versionProblems -join "`n  "))
}

# PowerShell 5.1 requires UTF-8 BOM for scripts with non-ASCII text.
$bomProblems = @()
foreach ($bomFile in @(
    $nsiPath,
    (Join-Path $installerRoot "install.ps1"),
    (Join-Path $installerRoot "uninstall.ps1"),
    (Join-Path $installerRoot "module_transaction.ps1"),
    (Join-Path $projectRoot "install.ps1"),
    (Join-Path $projectRoot "build_release.ps1"),
    (Join-Path $projectRoot "tools\sync_uninstall_entry.ps1")
)) {
    $bytes = [IO.File]::ReadAllBytes($bomFile)
    if ($bytes.Length -lt 3 -or $bytes[0] -ne 0xEF -or $bytes[1] -ne 0xBB -or $bytes[2] -ne 0xBF) {
        $bomProblems += "Missing UTF-8 BOM: $bomFile"
    }
}
if ($bomProblems.Count -gt 0) {
    throw ("Encoding problems:`n  " + ($bomProblems -join "`n  "))
}

# Scan installer, build, tools, control panel, and workflow files for stray control chars.
$corrupt = @()
$scanTargets = @(Get-ChildItem -LiteralPath $installerRoot -Filter *.ps1 -File)
foreach ($extra in @("build_pime_overlay.ps1", "build_release.ps1", "install.ps1")) {
    $path = Join-Path $projectRoot $extra
    if (Test-Path -LiteralPath $path) { $scanTargets += Get-Item -LiteralPath $path }
}
$toolsRoot = Join-Path $projectRoot "tools"
if (Test-Path -LiteralPath $toolsRoot) {
    $scanTargets += Get-ChildItem -LiteralPath $toolsRoot -Filter *.ps1 -File
}
$panelRoot = Join-Path $projectRoot "control_panel"
if (Test-Path -LiteralPath $panelRoot) {
    $scanTargets += Get-ChildItem -LiteralPath $panelRoot -Filter *.ps1 -File -Recurse
}
$workflowRoot = Join-Path $projectRoot ".github"
if (Test-Path -LiteralPath $workflowRoot) {
    $scanTargets += Get-ChildItem -LiteralPath $workflowRoot -Filter *.yml -File -Recurse
}
foreach ($script in $scanTargets) {
    $text = [IO.File]::ReadAllText($script.FullName)
    for ($index = 0; $index -lt $text.Length; $index++) {
        $code = [int][char]$text[$index]
        if ($code -lt 0x20 -and $text[$index] -notin @("`t", "`r", "`n")) {
            $corrupt += ("{0}: index {1} has control char 0x{2:X2}" -f $script.Name, $index, $code)
        }
    }
}
if ($corrupt.Count -gt 0) {
    throw ("Installer scripts contain control characters:`n  " + ($corrupt -join "`n  "))
}

# Every Windows path built from $env:WINDIR must resolve.
$unresolved = @()
foreach ($script in $scanTargets) {
    $text = [IO.File]::ReadAllText($script.FullName)
    foreach ($match in [regex]::Matches($text, 'Join-Path\s+\$env:WINDIR\s+"([^"]+)"')) {
        $candidate = Join-Path $env:WINDIR $match.Groups[1].Value
        if (-not (Test-Path -LiteralPath $candidate)) {
            $unresolved += "$($script.Name): $candidate"
        }
    }
}
if ($unresolved.Count -gt 0) {
    throw ("Installer builds Windows paths that do not exist:`n  " + ($unresolved -join "`n  "))
}

# Shortcut wiring must use FastBopomofo entry points and machine-wide locations.
$shortcutName = "極速注音.lnk"
$installText = [IO.File]::ReadAllText((Join-Path $installerRoot "install.ps1"), [Text.Encoding]::UTF8)
$uninstallText = [IO.File]::ReadAllText((Join-Path $installerRoot "uninstall.ps1"), [Text.Encoding]::UTF8)
$shortcutProblems = @()
if ($installText -notmatch [regex]::Escape($shortcutName)) {
    $shortcutProblems += "install.ps1 does not create desktop shortcut $shortcutName"
}
if ($uninstallText -notmatch [regex]::Escape($shortcutName)) {
    $shortcutProblems += "uninstall.ps1 does not remove desktop shortcut $shortcutName"
}
if ($installText -notmatch "launch_fast_bopomofo\.ps1") {
    $shortcutProblems += "install.ps1 does not point desktop shortcut to launch_fast_bopomofo.ps1"
}
if ($installText -notmatch "FastBopomofoControlPanel\.ps1") {
    $shortcutProblems += "install.ps1 does not point control panel shortcut to FastBopomofoControlPanel.ps1"
}
$launcherScript = Join-Path $projectRoot "control_panel\launch_fast_bopomofo.ps1"
if (-not (Test-Path -LiteralPath $launcherScript -PathType Leaf)) {
    Write-Output "NOTE: $launcherScript is not present yet (owned outside installer scope)."
}
if ($shortcutProblems.Count -gt 0) {
    throw ("Desktop shortcut wiring is inconsistent:`n  " + ($shortcutProblems -join "`n  "))
}

$contextProblems = @()
if ($installText -match "SpecialFolder\]::Desktop\)" -and
    $installText -notmatch "legacyDesktop") {
    $contextProblems += "install.ps1 uses current-user Desktop instead of CommonDesktopDirectory"
}
if ($installText -notmatch "CommonDesktopDirectory") {
    $contextProblems += "install.ps1 does not place desktop shortcut in CommonDesktopDirectory"
}
if ($installText -notmatch "CommonPrograms") {
    $contextProblems += "install.ps1 does not place Start menu shortcut in CommonPrograms"
}
foreach ($needle in @("CommonDesktopDirectory", "CommonPrograms", "SpecialFolder]::Desktop", "SpecialFolder]::Programs")) {
    if ($uninstallText -notmatch [regex]::Escape($needle)) {
        $contextProblems += "uninstall.ps1 does not clean shortcuts under $needle"
    }
}
if ($nsi -match "SetShellVarContext current") {
    $contextProblems += "NSIS uses SetShellVarContext current instead of all"
}
if ($contextProblems.Count -gt 0) {
    throw ("Shortcut location is wrong for a machine-wide install:`n  " + ($contextProblems -join "`n  "))
}

# Every tools\ file called by control_panel must ship via build_pime_overlay.ps1.
$overlayPath = Join-Path $projectRoot "build_pime_overlay.ps1"
if (-not (Test-Path -LiteralPath $overlayPath)) {
    throw "Missing build_pime_overlay.ps1: $overlayPath"
}
$shipped = [System.Collections.Generic.HashSet[string]]::new(
    [System.StringComparer]::OrdinalIgnoreCase)
$overlayText = [IO.File]::ReadAllText($overlayPath, [Text.Encoding]::UTF8)
foreach ($line in [IO.File]::ReadAllLines($overlayPath)) {
    if ($line -match '^\s*#') { continue }
    foreach ($match in [regex]::Matches($line, 'tools\\([A-Za-z0-9_.\-]+\.(?:ps1|py))')) {
        $shipped.Add($match.Groups[1].Value) | Out-Null
    }
}
foreach ($block in [regex]::Matches($overlayText, '(?s)foreach\s*\(\s*\$tool\s+in\s+@\((.*?)\)\s*\)\s*\{[^}]*tools\\\$tool')) {
    foreach ($item in [regex]::Matches($block.Groups[1].Value, '"([A-Za-z0-9_.\-]+\.(?:ps1|py))"')) {
        $shipped.Add($item.Groups[1].Value) | Out-Null
    }
}
$controlPanelFiles = @()
if (Test-Path -LiteralPath $panelRoot) {
    $controlPanelFiles = @(Get-ChildItem -LiteralPath $panelRoot -Filter *.ps1 -File -Recurse)
}
$referenced = [System.Collections.Generic.HashSet[string]]::new(
    [System.StringComparer]::OrdinalIgnoreCase)
foreach ($file in $controlPanelFiles) {
    $text = [IO.File]::ReadAllText($file.FullName)
    foreach ($pattern in @(
        '"tools"\s+"([A-Za-z0-9_.\-]+\.(?:ps1|py))"',
        'tools\\([A-Za-z0-9_.\-]+\.(?:ps1|py))')) {
        foreach ($match in [regex]::Matches($text, $pattern)) {
            $referenced.Add($match.Groups[1].Value) | Out-Null
        }
    }
}
$notShipped = @()
foreach ($name in $referenced) {
    if (-not $shipped.Contains($name)) {
        $notShipped += $name
    }
}
if ($notShipped.Count -gt 0) {
    throw ("Control panel calls these tools\ files not shipped by build_pime_overlay.ps1:`n  " +
        ($notShipped -join "`n  "))
}
if ($referenced.Count -eq 0) {
    throw "No tools\ references were discovered from control_panel"
}

Write-Output "PASS: installer scripts are packaged, BOM-encoded, free of legacy unsigned DLL paths and control characters, dynamically versioned, and properly wired"
