$ErrorActionPreference = "Stop"

$projectRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$distRoot = Join-Path $projectRoot "dist\PIME-overlay"
$moduleRoot = Join-Path $distRoot "python\input_methods\fast_bopomofo"
$coreDest = Join-Path $moduleRoot "bopomofo_core"
$chewingDest = Join-Path $moduleRoot "fast_libchewing"
$expectedGuid = "{C9EEDE52-A445-489B-ABEA-A58A16CB90EE}"

function Copy-RequiredFile {
    param(
        [string]$Source,
        [string]$Destination
    )
    if (-not (Test-Path -LiteralPath $Source -PathType Leaf)) {
        throw "Required overlay file is missing: $Source"
    }
    Copy-Item -LiteralPath $Source -Destination $Destination -Force
}

if (Test-Path -LiteralPath $distRoot) {
    $resolvedProject = [IO.Path]::GetFullPath($projectRoot).TrimEnd("\")
    $resolvedDist = [IO.Path]::GetFullPath($distRoot).TrimEnd("\")
    if (-not $resolvedDist.StartsWith($resolvedProject + "\", [StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to clean a distribution path outside the project."
    }
    # A running demo can lock the helper and its working directory. Fail before
    # removing any files, and never terminate an installed input method.
    foreach ($process in Get-Process -Name SmartPriorityCandidateUI,FastBopomofoCandidateUI -ErrorAction Ignore) {
        if ($process.Path -and $process.Path.StartsWith($resolvedDist + "\", [StringComparison]::OrdinalIgnoreCase)) {
            throw "Close the overlay helper (PID $($process.Id)) before rebuilding: $($process.Path)"
        }
    }
    Remove-Item -LiteralPath $resolvedDist -Recurse -Force
}

New-Item -ItemType Directory -Path $coreDest -Force | Out-Null
New-Item -ItemType Directory -Path $chewingDest -Force | Out-Null

# PIME input_methods package and module entry points.
$pimeModuleRoot = Join-Path $projectRoot "pime_module"
Copy-RequiredFile (Join-Path $pimeModuleRoot "input_methods_init.py") (Join-Path $distRoot "python\input_methods\__init__.py")
Copy-RequiredFile (Join-Path $pimeModuleRoot "__init__.py") (Join-Path $moduleRoot "__init__.py")

$imeJsonPath = Join-Path $pimeModuleRoot "ime.json"
Copy-RequiredFile $imeJsonPath (Join-Path $moduleRoot "ime.json")
Copy-RequiredFile (Join-Path $pimeModuleRoot "icon.ico") (Join-Path $moduleRoot "icon.ico")
Copy-RequiredFile (Join-Path $pimeModuleRoot "keyboard.ico") (Join-Path $moduleRoot "keyboard.ico")
$imeMeta = Get-Content -LiteralPath $imeJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
if ($imeMeta.guid -ne $expectedGuid) {
    throw "Unexpected profile GUID in pime_module/ime.json: '$($imeMeta.guid)' (expected '$expectedGuid')."
}

Copy-RequiredFile (Join-Path $pimeModuleRoot "fast_bopomofo_ime.py") (Join-Path $moduleRoot "fast_bopomofo_ime.py")
# Copy module helper mixins and types (ime_ranking, ime_completion, ime_types).
Get-ChildItem -LiteralPath $pimeModuleRoot -Filter "ime_*.py" -File |
    Copy-Item -Destination $moduleRoot -Force

# Module-level diagnostic and lexicon utilities.
Copy-RequiredFile (Join-Path $projectRoot "tools\import_ms_ime.py") (Join-Path $moduleRoot "import_ms_ime.py")
foreach ($name in "feedback-report.ps1", "prune_phrases.py", "list_hidden.py", "usage_stats.py") {
    Copy-RequiredFile (Join-Path $projectRoot $name) (Join-Path $moduleRoot $name)
}

# Control panel and required entry scripts (REBUILD.md).
$controlPanelSource = Join-Path $projectRoot "control_panel"
if (-not (Test-Path -LiteralPath $controlPanelSource -PathType Container)) {
    throw "Required control_panel directory is missing: $controlPanelSource"
}
Copy-Item -LiteralPath $controlPanelSource -Destination $moduleRoot -Recurse -Force
foreach ($entry in "FastBopomofoControlPanel.ps1", "launch_fast_bopomofo.ps1") {
    $entryPath = Join-Path $moduleRoot "control_panel\$entry"
    if (-not (Test-Path -LiteralPath $entryPath -PathType Leaf)) {
        throw "Required control panel entry is missing per REBUILD.md: $entryPath"
    }
}

# Bundled runtime tools invoked by the control panel and diagnostics.
$toolsDest = Join-Path $moduleRoot "tools"
New-Item -ItemType Directory -Path $toolsDest -Force | Out-Null
foreach ($tool in @(
    "health_check.ps1",
    "backup_user_data.ps1",
    "audit_text_service.ps1",
    "sync_user_data.py",
    "keymap_layout.py"
)) {
    Copy-RequiredFile (Join-Path $projectRoot "tools\$tool") (Join-Path $toolsDest $tool)
}

# Project and third-party license notices.
Copy-RequiredFile (Join-Path $projectRoot "THIRD_PARTY_NOTICES.txt") (Join-Path $moduleRoot "THIRD_PARTY_NOTICES.txt")
Copy-RequiredFile (Join-Path $projectRoot "LICENSE") (Join-Path $moduleRoot "LICENSE")
foreach ($license in @(
    "rime-essay-LICENSE.txt",
    "MOE-OPEN-DATA-NOTICE.txt",
    "McBopomofo-LICENSE.txt",
    "libchewing-data-CC-BY-4.0.txt"
)) {
    Copy-RequiredFile (Join-Path $projectRoot "licenses\$license") (Join-Path $moduleRoot $license)
}

# Core Python package and data tables.
Get-ChildItem -LiteralPath (Join-Path $projectRoot "bopomofo_core") -Filter "*.py" -File |
    Copy-Item -Destination $coreDest -Force
$coreData = Join-Path $projectRoot "bopomofo_core\data"
if (Test-Path -LiteralPath $coreData -PathType Container) {
    Copy-Item -LiteralPath $coreData -Destination $coreDest -Recurse -Force
}

# Package libchewing runtime under fast_libchewing inside the module (REBUILD.md).
$runtimeChewing = Join-Path $projectRoot "pime_runtime\libchewing"
foreach ($name in "__init__.py", "libchewing.py", "chewing.dll") {
    Copy-RequiredFile (Join-Path $runtimeChewing $name) (Join-Path $chewingDest $name)
}
$chewingDataDest = Join-Path $chewingDest "data"
New-Item -ItemType Directory -Path $chewingDataDest -Force | Out-Null
foreach ($name in "word.dat", "tsi.dat", "swkb.dat", "symbols.dat") {
    Copy-RequiredFile (Join-Path $runtimeChewing "data\$name") (Join-Path $chewingDataDest $name)
}

# Build the out-of-process candidate window helper directly from source into
# <module>/helper/. No prebuilt binary is required or trusted, and no running
# processes are terminated by this build script.
$helperBuildScript = Join-Path $projectRoot "native_ui\helper\build_helper.ps1"
$helperDest = Join-Path $moduleRoot "helper"
New-Item -ItemType Directory -Path $helperDest -Force | Out-Null
$helperOutput = & $helperBuildScript -Architecture x64 -Configuration Release -OutputDirectory $helperDest
$helperExit = $LASTEXITCODE
if ($helperExit -ne 0) {
    throw "Building FastBopomofoCandidateUI.exe failed (exit code $helperExit)."
}
$helperExe = Join-Path $helperDest "FastBopomofoCandidateUI.exe"
if (-not (Test-Path -LiteralPath $helperExe -PathType Leaf)) {
    throw "Expected candidate UI helper was not produced: $helperExe (build output: $helperOutput)"
}
Copy-RequiredFile (Join-Path $projectRoot "native_ui\LGPL-2.0.txt") (Join-Path $helperDest "LGPL-2.0.txt")

# Ship LGPL-2.0 notice and corresponding source for the out-of-process helper.
# Legacy unsigned in-process PIMETextService.dll paths have been removed.
$nativeUiSource = Join-Path $projectRoot "native_ui"
$nativeUiDest = Join-Path $distRoot "native_ui"
$nativeUiHelperDest = Join-Path $nativeUiDest "helper"
New-Item -ItemType Directory -Path $nativeUiHelperDest -Force | Out-Null
Copy-RequiredFile (Join-Path $nativeUiSource "LGPL-2.0.txt") (Join-Path $nativeUiDest "LGPL-2.0.txt")
Copy-RequiredFile (Join-Path $nativeUiSource "README.md") (Join-Path $nativeUiDest "README.md")
Copy-RequiredFile (Join-Path $nativeUiSource "helper\CMakeLists.txt") (Join-Path $nativeUiHelperDest "CMakeLists.txt")
Copy-RequiredFile (Join-Path $nativeUiSource "helper\icon.rc.in") (Join-Path $nativeUiHelperDest "icon.rc.in")
Copy-RequiredFile (Join-Path $pimeModuleRoot 'icon.ico') (Join-Path $nativeUiHelperDest 'icon.ico')
Copy-RequiredFile (Join-Path $nativeUiSource "helper\build_helper.ps1") (Join-Path $nativeUiHelperDest "build_helper.ps1")
Copy-Item -LiteralPath (Join-Path $nativeUiSource "helper\src") `
    -Destination (Join-Path $nativeUiHelperDest "src") -Recurse -Force

Write-Output $distRoot
