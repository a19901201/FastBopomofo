# Standalone overlay artifact verification (Windows PowerShell 5.1 compatible).
#
# Checks the built dist\PIME-overlay\python\input_methods\fast_bopomofo payload
# against the REBUILD.md component contracts:
#   1. Expected module files, fast_bopomofo_ime.py class & fast_libchewing import,
#      fast_libchewing runtime/data, control_panel entry points, helper payload,
#      and absence of legacy SmartPriority / PinnedBopomofo filenames.
#   2. dist ime.json matches pime_module\ime.json byte-for-byte and carries the
#      expected GUID, moduleName, and serviceName.
#   3. Helper executable contains UTF-16LE named pipe and instance mutex strings
#      for FastBopomofo and does not carry the legacy SmartPriority ones.
#   4. Copying the built module into an isolated temporary fake PIME tree (with
#      APPDATA redirected to a fake user_data folder and restored in finally)
#      and running Install-FastBopomofoModuleTransaction succeeds for both
#      first install and update while leaving legacy/foreign sentinels untouched.
[CmdletBinding()]
param(
    [string]$OverlayRoot
)

$ErrorActionPreference = "Stop"

$projectRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "..")).TrimEnd("\")
if (-not $OverlayRoot) {
    $OverlayRoot = Join-Path $projectRoot "dist\PIME-overlay"
}
$resolvedOverlayRoot = [IO.Path]::GetFullPath($OverlayRoot).TrimEnd("\")
$inputMethodsRoot = Join-Path $resolvedOverlayRoot "python\input_methods"
$inputMethodsInit = Join-Path $inputMethodsRoot "__init__.py"
$moduleRoot = Join-Path $inputMethodsRoot "fast_bopomofo"
$sourceImeJsonPath = Join-Path $projectRoot "pime_module\ime.json"
$transactionHelper = Join-Path $projectRoot "installer\module_transaction.ps1"

$expectedGuid = "{C9EEDE52-A445-489B-ABEA-A58A16CB90EE}"
$expectedModuleName = "fast_bopomofo_ime"
$expectedServiceName = "FastBopomofoTextService"
$expectedPipeName = "\\.\pipe\FastBopomofo.CandidateUI"
$expectedMutexName = "Local\FastBopomofo.CandidateUI"
$legacyPipeName = "\\.\pipe\SmartPriorityBopomofo.CandidateUI"
$legacyMutexName = "Local\SmartPriorityBopomofo.CandidateUI"

$problems = New-Object System.Collections.Generic.List[string]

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

function Test-ByteSequence {
    param(
        [Parameter(Mandatory = $true)][byte[]]$Haystack,
        [Parameter(Mandatory = $true)][byte[]]$Needle
    )
    if ($Needle.Length -eq 0 -or $Haystack.Length -lt $Needle.Length) {
        return $false
    }
    $first = $Needle[0]
    $limit = $Haystack.Length - $Needle.Length
    $offset = 0
    while ($offset -le $limit) {
        $idx = [Array]::IndexOf($Haystack, $first, $offset)
        if ($idx -lt 0 -or $idx -gt $limit) {
            return $false
        }
        $matched = $true
        for ($i = 1; $i -lt $Needle.Length; $i++) {
            if ($Haystack[$idx + $i] -ne $Needle[$i]) {
                $matched = $false
                break
            }
        }
        if ($matched) {
            return $true
        }
        $offset = $idx + 1
    }
    return $false
}

function Test-Utf16LeNullTerminatedString {
    param(
        [Parameter(Mandatory = $true)][byte[]]$Bytes,
        [Parameter(Mandatory = $true)][string]$Text
    )
    $needle = [Text.Encoding]::Unicode.GetBytes($Text + [char]0)
    return (Test-ByteSequence -Haystack $Bytes -Needle $needle)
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

# --- 1. Required and forbidden overlay artifacts ---
if (-not (Test-Path -LiteralPath $resolvedOverlayRoot -PathType Container)) {
    throw "Overlay directory not found: $resolvedOverlayRoot"
}
if (-not (Test-Path -LiteralPath $inputMethodsInit -PathType Leaf)) {
    $problems.Add("missing python/input_methods/__init__.py in overlay")
}
if (-not (Test-Path -LiteralPath $moduleRoot -PathType Container)) {
    throw "Overlay module directory not found: $moduleRoot"
}

$requiredRelativeFiles = @(
    "__init__.py",
    "ime.json",
    "icon.ico",
    "keyboard.ico",
    "fast_bopomofo_ime.py",
    "import_ms_ime.py",
    "ime_completion.py",
    "ime_ranking.py",
    "ime_types.py",
    "fast_libchewing\__init__.py",
    "fast_libchewing\libchewing.py",
    "fast_libchewing\chewing.dll",
    "fast_libchewing\data\word.dat",
    "fast_libchewing\data\tsi.dat",
    "fast_libchewing\data\swkb.dat",
    "fast_libchewing\data\symbols.dat",
    "bopomofo_core\candidate_ui_client.py",
    "control_panel\FastBopomofoControlPanel.ps1",
    "control_panel\launch_fast_bopomofo.ps1",
    "control_panel\launch_panel.pyw",
    "control_panel\update_check.ps1",
    "control_panel\update_tasks.ps1",
    "control_panel\scheduled_update.ps1",
    "control_panel\logging.ps1",
    "helper\FastBopomofoCandidateUI.exe",
    "helper\LGPL-2.0.txt"
)
foreach ($relative in $requiredRelativeFiles) {
    $full = Join-Path $moduleRoot $relative
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) {
        $problems.Add("missing overlay artifact: $($relative.Replace('\', '/'))")
    }
}

$forbiddenRelativePaths = @(
    "pinned_bopomofo_ime.py",
    "pinned_libchewing",
    "helper\SmartPriorityCandidateUI.exe",
    "control_panel\SmartPriorityControlPanel.ps1",
    "control_panel\launch_smart_priority.ps1"
)
foreach ($relative in $forbiddenRelativePaths) {
    $full = Join-Path $moduleRoot $relative
    if (Test-Path -LiteralPath $full) {
        $problems.Add("legacy artifact must not exist in overlay: $($relative.Replace('\', '/'))")
    }
}

# --- 2. ime.json matches source and REBUILD.md contract ---
$distImeJsonPath = Join-Path $moduleRoot "ime.json"
if (-not (Test-Path -LiteralPath $sourceImeJsonPath -PathType Leaf)) {
    $problems.Add("missing source pime_module/ime.json")
}
elseif (Test-Path -LiteralPath $distImeJsonPath -PathType Leaf) {
    $sourceImeHash = Get-Sha256Hex -Path $sourceImeJsonPath
    $distImeHash = Get-Sha256Hex -Path $distImeJsonPath
    if ($sourceImeHash -ne $distImeHash) {
        $problems.Add("dist ime.json does not match pime_module/ime.json (sha256 mismatch)")
    }
    try {
        $ime = [IO.File]::ReadAllText($distImeJsonPath, [Text.Encoding]::UTF8) | ConvertFrom-Json
        if (-not $ime.name) { $problems.Add("ime.json missing name") }
        if ($ime.icon -ne 'icon.ico') { $problems.Add('ime.json must reference icon.ico') }
        if ($ime.win8_icon -ne 'keyboard.ico' -or
            (Get-FileHash (Join-Path $moduleRoot 'keyboard.ico')).Hash -ne (Get-FileHash (Join-Path $projectRoot 'pime_module/keyboard.ico')).Hash) {
            $problems.Add('keyboard picker icon mismatch')
        }
        if ((Get-FileHash (Join-Path $moduleRoot 'icon.ico')).Hash -ne (Get-FileHash (Join-Path $projectRoot 'pime_module/icon.ico')).Hash) {
            $problems.Add('overlay icon differs from source')
        }
        if (-not $ime.version) { $problems.Add("ime.json missing version") }
        if ($ime.guid -ne $expectedGuid) {
            $problems.Add("ime.json guid mismatch: expected '$expectedGuid', got '$($ime.guid)'")
        }
        if ($ime.moduleName -ne $expectedModuleName) {
            $problems.Add("ime.json moduleName mismatch: expected '$expectedModuleName', got '$($ime.moduleName)'")
        }
        if ($ime.serviceName -ne $expectedServiceName) {
            $problems.Add("ime.json serviceName mismatch: expected '$expectedServiceName', got '$($ime.serviceName)'")
        }
    }
    catch {
        $problems.Add("failed to parse dist ime.json: $($_.Exception.Message)")
    }
}

# --- 3. Python module class, package import, and pipe contract ---
$imeModulePath = Join-Path $moduleRoot "fast_bopomofo_ime.py"
if (Test-Path -LiteralPath $imeModulePath -PathType Leaf) {
    $imeModuleText = [IO.File]::ReadAllText($imeModulePath, [Text.Encoding]::UTF8)
    if ($imeModuleText -notmatch '\bclass\s+FastBopomofoTextService\b') {
        $problems.Add("fast_bopomofo_ime.py does not define FastBopomofoTextService")
    }
    if ($imeModuleText -notmatch 'from\s+\.\s+import\s+fast_libchewing\b' -and
        $imeModuleText -notmatch 'from\s+\.fast_libchewing\s+import\b') {
        $problems.Add("fast_bopomofo_ime.py does not import fast_libchewing from the same package")
    }
}

$clientPath = Join-Path $moduleRoot "bopomofo_core\candidate_ui_client.py"
if (Test-Path -LiteralPath $clientPath -PathType Leaf) {
    $clientText = [IO.File]::ReadAllText($clientPath, [Text.Encoding]::UTF8)
    if (-not $clientText.Contains($expectedPipeName)) {
        $problems.Add("candidate_ui_client.py does not reference pipe '$expectedPipeName'")
    }
    if (-not $clientText.Contains("FastBopomofoCandidateUI.exe")) {
        $problems.Add("candidate_ui_client.py does not reference FastBopomofoCandidateUI.exe")
    }
    if ($clientText.Contains($legacyPipeName)) {
        $problems.Add("candidate_ui_client.py still references legacy pipe '$legacyPipeName'")
    }
    if ($clientText.Contains("SmartPriorityCandidateUI.exe")) {
        $problems.Add("candidate_ui_client.py still references legacy SmartPriorityCandidateUI.exe")
    }
}

# --- 4. Helper executable UTF-16LE pipe and mutex strings ---
$helperPath = Join-Path $moduleRoot "helper\FastBopomofoCandidateUI.exe"
if (Test-Path -LiteralPath $helperPath -PathType Leaf) {
    $helperBytes = [IO.File]::ReadAllBytes($helperPath)
    if ($helperBytes.Length -eq 0) {
        $problems.Add("FastBopomofoCandidateUI.exe is empty")
    }
    else {
        if (-not (Test-Utf16LeNullTerminatedString -Bytes $helperBytes -Text $expectedPipeName)) {
            $problems.Add("FastBopomofoCandidateUI.exe missing UTF-16LE pipe string '$expectedPipeName'")
        }
        if (-not (Test-Utf16LeNullTerminatedString -Bytes $helperBytes -Text $expectedMutexName)) {
            $problems.Add("FastBopomofoCandidateUI.exe missing UTF-16LE mutex string '$expectedMutexName'")
        }
        if (Test-Utf16LeNullTerminatedString -Bytes $helperBytes -Text $legacyPipeName) {
            $problems.Add("FastBopomofoCandidateUI.exe still contains legacy UTF-16LE pipe string '$legacyPipeName'")
        }
        if (Test-Utf16LeNullTerminatedString -Bytes $helperBytes -Text $legacyMutexName) {
            $problems.Add("FastBopomofoCandidateUI.exe still contains legacy UTF-16LE mutex string '$legacyMutexName'")
        }
    }
}

# --- 5. Isolated fake PIME first-install and update transactions ---
function Assert-TransactionState {
    param(
        [Parameter(Mandatory = $true)][string]$Phase,
        [Parameter(Mandatory = $true)][string]$TargetModule,
        [Parameter(Mandatory = $true)][hashtable]$ExpectedManifest,
        [Parameter(Mandatory = $true)][string]$TransactionParent,
        [Parameter(Mandatory = $true)][string]$InputMethodsRoot,
        [Parameter(Mandatory = $true)][string[]]$SentinelRoots,
        [Parameter(Mandatory = $true)][hashtable]$SentinelBaseline
    )
    if (-not (Test-Path -LiteralPath $TargetModule -PathType Container)) {
        $problems.Add("$Phase did not produce target module directory")
    }
    else {
        $actualManifest = Get-TreeManifest -Root $TargetModule
        foreach ($diff in (Compare-TreeManifest -Expected $ExpectedManifest -Actual $actualManifest -Label $Phase)) {
            $problems.Add($diff)
        }
    }
    $leftover = @(Get-ChildItem -LiteralPath $TransactionParent -Directory -Force -Filter ".fastbopomofo-module-update-*")
    if ($leftover.Count -ne 0) {
        $problems.Add("$Phase left transaction directories behind: $($leftover.Name -join ', ')")
    }
    $imeDirs = @((Get-ChildItem -LiteralPath $InputMethodsRoot -Directory -Force | Sort-Object Name).Name)
    if (($imeDirs -join ",") -ne "chewing,fast_bopomofo,pinned_bopomofo") {
        $problems.Add("unexpected input_methods directories after ${Phase}: $($imeDirs -join ', ')")
    }
    foreach ($sentinelRoot in $SentinelRoots) {
        $after = Get-TreeManifest -Root $sentinelRoot
        $label = "$Phase sentinel " + (Split-Path -Leaf $sentinelRoot)
        foreach ($diff in (Compare-TreeManifest -Expected $SentinelBaseline[$sentinelRoot] -Actual $after -Label $label)) {
            $problems.Add($diff)
        }
    }
}

if (-not (Test-Path -LiteralPath $transactionHelper -PathType Leaf)) {
    $problems.Add("missing installer/module_transaction.ps1")
}
else {
    $tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("fastbopomofo-verify-overlay-" + [Guid]::NewGuid().ToString("N"))
    $previousAppData = $env:APPDATA
    try {
        $stagedSource = Join-Path $tempRoot "staged\fast_bopomofo"
        $fakePimeRoot = Join-Path $tempRoot "fake-pime"
        $fakePythonRoot = Join-Path $fakePimeRoot "python"
        $fakeInputMethods = Join-Path $fakePythonRoot "input_methods"
        $fakeUserDataRoot = Join-Path $fakePimeRoot "user_data"
        $targetModule = Join-Path $fakeInputMethods "fast_bopomofo"

        New-Item -ItemType Directory -Path $stagedSource -Force | Out-Null
        Get-ChildItem -LiteralPath $moduleRoot -Force |
            Copy-Item -Destination $stagedSource -Recurse -Force
        $expectedModuleManifest = Get-TreeManifest -Root $stagedSource

        # Prepare fake PIME tree with real legacy module (pinned_bopomofo),
        # another IME (chewing), legacy user data (PinnedBopomofo), and an
        # unrelated unfinished transaction directory as sentinels.
        New-Item -ItemType Directory -Path $fakeInputMethods -Force | Out-Null
        $sentinelLegacyImeDir = Join-Path $fakeInputMethods "pinned_bopomofo"
        $sentinelChewingDir = Join-Path $fakeInputMethods "chewing"
        $sentinelUserDataDir = Join-Path $fakeUserDataRoot "PinnedBopomofo"
        $sentinelTxDir = Join-Path $fakePythonRoot ".smartpriority-module-update-0123456789abcdef0123456789abcdef"
        $sentinelTxBackup = Join-Path $sentinelTxDir "backup\pinned_bopomofo"
        New-Item -ItemType Directory -Path $sentinelLegacyImeDir, $sentinelChewingDir, $sentinelUserDataDir, $sentinelTxBackup -Force | Out-Null

        # Redirect APPDATA into the isolated fake user_data directory.
        $env:APPDATA = $fakeUserDataRoot

        $utf8NoBom = New-Object Text.UTF8Encoding($false)
        [IO.File]::WriteAllText((Join-Path $sentinelLegacyImeDir "ime.json"), '{"name":"SmartPriority","version":"0.9.0-legacy"}', $utf8NoBom)
        [IO.File]::WriteAllText((Join-Path $sentinelLegacyImeDir "sentinel.txt"), "legacy-pinned-bopomofo-untouched", $utf8NoBom)
        [IO.File]::WriteAllText((Join-Path $sentinelChewingDir "sentinel.txt"), "other-ime-untouched", $utf8NoBom)
        [IO.File]::WriteAllText((Join-Path $sentinelUserDataDir "prefs.json"), '{"owner":"legacy"}', $utf8NoBom)
        [IO.File]::WriteAllText((Join-Path $sentinelTxDir "manifest.json"), '{"product":"PinnedBopomofo","productGuid":"00000000-0000-0000-0000-000000000000"}', $utf8NoBom)
        [IO.File]::WriteAllText((Join-Path $sentinelTxBackup "legacy.txt"), "legacy-tx-untouched", $utf8NoBom)

        $sentinelRoots = @(
            $sentinelLegacyImeDir,
            $sentinelChewingDir,
            $sentinelUserDataDir,
            $sentinelTxDir
        )
        $sentinelBaseline = @{}
        foreach ($sentinelRoot in $sentinelRoots) {
            $sentinelBaseline[$sentinelRoot] = Get-TreeManifest -Root $sentinelRoot
        }

        . $transactionHelper
        $installCommand = Get-Command -Name "Install-FastBopomofoModuleTransaction" -CommandType Function -ErrorAction SilentlyContinue
        if ($null -eq $installCommand) {
            $problems.Add("installer/module_transaction.ps1 does not define Install-FastBopomofoModuleTransaction")
        }
        else {
            # 5a. First install (target does not exist yet)
            Install-FastBopomofoModuleTransaction `
                -SourceDirectory $stagedSource `
                -TargetDirectory $targetModule `
                -TransactionParent $fakePythonRoot

            Assert-TransactionState `
                -Phase "first-install" `
                -TargetModule $targetModule `
                -ExpectedManifest $expectedModuleManifest `
                -TransactionParent $fakePythonRoot `
                -InputMethodsRoot $fakeInputMethods `
                -SentinelRoots $sentinelRoots `
                -SentinelBaseline $sentinelBaseline

            # 5b. Update install (plant old-only marker and stale ime.json in target)
            if (Test-Path -LiteralPath $targetModule -PathType Container) {
                $oldMarkerPath = Join-Path $targetModule "old-only-sentinel.txt"
                [IO.File]::WriteAllText($oldMarkerPath, "should-be-replaced", $utf8NoBom)
                $installedJson = Join-Path $targetModule 'ime.json'
                [IO.File]::WriteAllText($installedJson, '{"guid":"{00000000-0000-0000-0000-000000000000}"}', $utf8NoBom)
                $rejected = $false
                try { Assert-FastBopomofoInstalledOwner -Path $targetModule }
                catch { $rejected = $_.Exception.Message.Contains('unrecognized input method') }
                if (-not $rejected) { throw 'Foreign profile in the target directory was not rejected.' }
                $oldIme = @{ guid = $expectedGuid; version = '0.9.0' } | ConvertTo-Json
                [IO.File]::WriteAllText($installedJson, $oldIme, $utf8NoBom)
                Assert-FastBopomofoInstalledOwner -Path $targetModule

                Install-FastBopomofoModuleTransaction `
                    -SourceDirectory $stagedSource `
                    -TargetDirectory $targetModule `
                    -TransactionParent $fakePythonRoot

                if (Test-Path -LiteralPath $oldMarkerPath) {
                    $problems.Add("update-install did not remove old-only-sentinel.txt from previous module")
                }

                Assert-TransactionState `
                    -Phase "update-install" `
                    -TargetModule $targetModule `
                    -ExpectedManifest $expectedModuleManifest `
                    -TransactionParent $fakePythonRoot `
                    -InputMethodsRoot $fakeInputMethods `
                    -SentinelRoots $sentinelRoots `
                    -SentinelBaseline $sentinelBaseline
            }
        }
    }
    catch {
        $problems.Add("isolated fake PIME transaction verification failed: $($_.Exception.Message)")
    }
    finally {
        if ($null -eq $previousAppData) {
            Remove-Item Env:APPDATA -ErrorAction SilentlyContinue
        }
        else {
            $env:APPDATA = $previousAppData
        }
        if (Test-Path -LiteralPath $tempRoot) {
            Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

if ($problems.Count -gt 0) {
    throw ("Overlay verification failed:`n  " + ($problems -join "`n  "))
}

Write-Output "PASS: overlay artifacts, ime.json source match, helper UTF-16LE pipe/mutex, and isolated fake-PIME first-install/update transactions verified"
