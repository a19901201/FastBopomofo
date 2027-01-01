# Isolated resilience and isolation checks for FastBopomofo installer scripts.
$ErrorActionPreference = "Stop"

$projectRoot = Split-Path -Parent $PSScriptRoot
$installPath = Join-Path $projectRoot "installer\install.ps1"
$uninstallPath = Join-Path $projectRoot "installer\uninstall.ps1"
$transactionHelper = Join-Path $projectRoot "installer\module_transaction.ps1"

$install = [IO.File]::ReadAllText($installPath, [Text.Encoding]::UTF8)
$uninstall = [IO.File]::ReadAllText($uninstallPath, [Text.Encoding]::UTF8)

$problems = @()

# --- 1. Registry detection must validate the directory ---
if ($install -notmatch 'function\s+Find-PimeInstallRoot') {
    $problems += "install.ps1 no longer defines Find-PimeInstallRoot"
}
elseif ($install -match '(?s)function\s+Find-PimeInstallRoot.*?\r?\n\}') {
    if ($Matches[0] -notmatch 'Test-Path\s+-LiteralPath\s+\$root') {
        $problems += "Find-PimeInstallRoot no longer validates the directory it reads from the registry"
    }
}
$uses = [regex]::Matches($install, 'Find-PimeInstallRoot\s+-RegistryPaths').Count
if ($uses -lt 2) {
    $problems += "install.ps1 must resolve the PIME root through Find-PimeInstallRoot both before and after installing the bundled PIME (found $uses call sites)"
}
if ($install -notmatch 'Get-AuthenticodeSignature\s+-LiteralPath\s+\$pimeInstaller') {
    $problems += "install.ps1 no longer checks the bundled PIME installer Authenticode signature"
}

# --- 2. Process stopping must be path-scoped and wait for exit ---
foreach ($entry in @(
    @{ Name = "install.ps1"; Text = $install },
    @{ Name = "uninstall.ps1"; Text = $uninstall }
)) {
    if ($entry.Text -notmatch 'function\s+Stop-FastBopomofoHelperAndPanel') {
        $problems += "$($entry.Name) no longer defines path-scoped Stop-FastBopomofoHelperAndPanel"
    }
    if ($entry.Text -notmatch 'WaitForExit') {
        $problems += "$($entry.Name) no longer waits for stopped processes to exit"
    }
    if ($entry.Text -match 'WaitForExit\(5000\)\s*\|\s*Out-Null') {
        $problems += "$($entry.Name) ignores whether the stopped process actually exited"
    }
}

# --- 3. Transaction lock, recovery, and parameter contract ---
if ($install -notmatch 'Install-FastBopomofoModuleTransaction') {
    $problems += "install.ps1 no longer replaces the module through Install-FastBopomofoModuleTransaction"
}
foreach ($entry in @(
    @{ Name = "install.ps1"; Text = $install },
    @{ Name = "uninstall.ps1"; Text = $uninstall }
)) {
    if ($entry.Text -notmatch '\.\s*\(Join-Path\s+\$PSScriptRoot\s+"module_transaction\.ps1"\)') {
        $problems += "$($entry.Name) no longer dot-sources module_transaction.ps1"
    }
    if ($entry.Text -notmatch 'Enter-FastBopomofoModuleTransactionLock' -or
        $entry.Text -notmatch 'Recover-FastBopomofoModuleTransaction' -or
        $entry.Text -notmatch 'Exit-FastBopomofoModuleTransactionLock') {
        $problems += "$($entry.Name) no longer shares the module transaction lock and recovery helpers"
    }
}
$uninstallLockReleaseIndex = $uninstall.LastIndexOf('Exit-FastBopomofoModuleTransactionLock')
$languageCleanupIndex = $uninstall.IndexOf('Get-WinUserLanguageList')
$profileCleanupIndex = $uninstall.IndexOf('Remove-Item -LiteralPath $profileKey')
if ($uninstallLockReleaseIndex -lt $languageCleanupIndex -or
    $uninstallLockReleaseIndex -lt $profileCleanupIndex) {
    $problems += "uninstall.ps1 must hold the shared lock through language and CTF profile cleanup"
}
if ($install -notmatch '(?s)Install-FastBopomofoModuleTransaction `.*?-LockAlreadyHeld') {
    $problems += "install.ps1 must hold the shared module lock across the module transaction"
}
if ($uninstall -notmatch 'Remove-DirectoryWithRetry') {
    $problems += "uninstall.ps1 no longer retries module-directory removal"
}

# --- 4. Protect other input methods and existing default choice ---
if ($install -match 'input_methods\\chewing') {
    $problems += "install.ps1 must not delete or modify PIME's chewing input method"
}
if ($install -match 'InputMethodTips\.Insert\(\s*0') {
    $problems += "install.ps1 must append FastBopomofo instead of forcing it to index 0"
}
$overrideMatches = [regex]::Matches($install, 'Set-WinDefaultInputMethodOverride')
if ($overrideMatches.Count -ne 1) {
    $problems += "install.ps1 must call Set-WinDefaultInputMethodOverride in exactly one opt-in helper location (found $($overrideMatches.Count))"
}
elseif ($install -notmatch '(?s)function\s+Set-FastBopomofoDefaultInputMethod\s*\{.*?Set-WinDefaultInputMethodOverride.*?\r?\n\}') {
    $problems += "Set-WinDefaultInputMethodOverride must be confined inside Set-FastBopomofoDefaultInputMethod"
}
if ($install -notmatch '\[switch\]\$SetAsDefaultInputMethod') {
    $problems += "install.ps1 must expose opt-in [switch]`$SetAsDefaultInputMethod (default false)"
}
$chewingClearIndex = $install.IndexOf('Remove-FastBopomofoNewlyAddedChewingFromLanguageList `')
$languageSetIndex = $install.IndexOf('Set-WinUserLanguageList -LanguageList $languages -Force')
$defaultApplyIndex = $install.IndexOf('if ($SetAsDefaultInputMethod)')
$regsvrIndex = $install.IndexOf('SysWOW64\regsvr32.exe')
if ($defaultApplyIndex -lt 0 -or
    $defaultApplyIndex -lt $regsvrIndex -or
    $defaultApplyIndex -lt $chewingClearIndex -or
    $defaultApplyIndex -lt $languageSetIndex) {
    $problems += "install.ps1 must only apply default input method override when -SetAsDefaultInputMethod is set, after regsvr32, chewing language-list cleanup, and Set-WinUserLanguageList"
}
if ($install -match 'reg\.exe|ntuser\.dat|RegistryHive\]::Users|__FastBopomofo_DefaultUser|Renumber') {
    $problems += "install.ps1 must not mount Default User, edit other accounts' hives, or renumber registry entries"
}
if ($install -match 'Copy-Item.*PIMETextService\.dll') {
    $problems += "install.ps1 must never copy or replace shared PIMETextService.dll binaries"
}
if ($uninstall -match 'Copy-Item.*PIMETextService\.dll') {
    $problems += "uninstall.ps1 must never copy or replace shared PIMETextService.dll binaries"
}

# --- 5. Extract and test pure path-scoping helpers from installer/install.ps1 ---
$parseErrors = $null
$tokens = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($installPath, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors -and $parseErrors.Count -gt 0) {
    $problems += "installer/install.ps1 has PowerShell parse errors: $($parseErrors[0].Message)"
}
else {
    foreach ($fnName in @("Test-FastBopomofoPathUnderRoot", "Test-FastBopomofoControlPanelCommandLine")) {
        $fnAst = $ast.Find({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $fnName
        }, $true)
        if ($null -eq $fnAst) {
            $problems += "installer/install.ps1 is missing function $fnName"
        }
        else {
            . ([scriptblock]::Create($fnAst.Extent.Text))
        }
    }
    $ownModule = "C:\Program Files (x86)\PIME\python\input_methods\fast_bopomofo"
    $otherModule = "C:\Program Files (x86)\PIME\python\input_methods\pinned_bopomofo"
    if (-not (Test-FastBopomofoPathUnderRoot -Path "$ownModule\helper\FastBopomofoCandidateUI.exe" -RootPath $ownModule)) {
        $problems += "Test-FastBopomofoPathUnderRoot rejected FastBopomofo's own helper path"
    }
    if (Test-FastBopomofoPathUnderRoot -Path "$otherModule\helper\SmartPriorityCandidateUI.exe" -RootPath $ownModule) {
        $problems += "Test-FastBopomofoPathUnderRoot matched upstream SmartPriority helper path"
    }
    if (Test-FastBopomofoPathUnderRoot -Path ($ownModule + "_other\helper\FastBopomofoCandidateUI.exe") -RootPath $ownModule) {
        $problems += "Test-FastBopomofoPathUnderRoot matched sibling prefix directory"
    }
    if (-not (Test-FastBopomofoControlPanelCommandLine -CommandLine "powershell.exe -NoProfile -File `"$ownModule\control_panel\FastBopomofoControlPanel.ps1`"" -ModulePath $ownModule)) {
        $problems += "Test-FastBopomofoControlPanelCommandLine rejected FastBopomofo's own control panel"
    }
    if (-not (Test-FastBopomofoControlPanelCommandLine -CommandLine "powershell.exe -NoProfile -File `"$ownModule\control_panel\SmartPriorityControlPanel.ps1`"" -ModulePath $ownModule)) {
        $problems += "Test-FastBopomofoControlPanelCommandLine rejected legacy control panel under fast_bopomofo"
    }
    if (Test-FastBopomofoControlPanelCommandLine -CommandLine "powershell.exe -NoProfile -File `"$otherModule\control_panel\SmartPriorityControlPanel.ps1`"" -ModulePath $ownModule) {
        $problems += "Test-FastBopomofoControlPanelCommandLine matched upstream control panel"
    }
    if (Test-FastBopomofoControlPanelCommandLine -CommandLine "powershell.exe -Command `"Write-Output '$ownModule\control_panel\FastBopomofoControlPanel.ps1'`"" -ModulePath $ownModule) {
        $problems += "Test-FastBopomofoControlPanelCommandLine matched a diagnostic one-liner without -File"
    }
}

# --- 6. Verify module_transaction.ps1 parses and keeps Install-FastBopomofoModuleTransaction parameters ---
. $transactionHelper
$txCmd = Get-Command -Name "Install-FastBopomofoModuleTransaction" -ErrorAction Stop
foreach ($expectedParam in @("SourceDirectory", "TargetDirectory", "TransactionParent", "PythonExecutable", "LockAlreadyHeld")) {
    if (-not $txCmd.Parameters.ContainsKey($expectedParam)) {
        $problems += "Install-FastBopomofoModuleTransaction is missing parameter -$expectedParam"
    }
}

# --- 7. Exercise isolated first install, update, failure rollback, crash recovery, and preservation ---
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ("fastbopomofo-transaction-" + [Guid]::NewGuid().ToString("N"))
$pythonRoot = Join-Path $testRoot "python"
$methodsRoot = Join-Path $pythonRoot "input_methods"
$sourceRoot = Join-Path $testRoot "source"
$fakeAppData = Join-Path $testRoot "appdata"
$failingCompiler = Join-Path $testRoot "failing-python.cmd"
$targetModule = Join-Path $methodsRoot "fast_bopomofo"
$chewingModule = Join-Path $methodsRoot "chewing"
$upstreamModule = Join-Path $methodsRoot "pinned_bopomofo"
$otherModule = Join-Path $methodsRoot "other_ime"
$upstreamUserData = Join-Path $fakeAppData "PinnedBopomofo\user.json"
$fastUserData = Join-Path $fakeAppData "FastBopomofo\user.json"
$legacyTxRoot = Join-Path $pythonRoot (".smartpriority-module-update-" + ("a" * 32))
$legacyTxBackupFile = Join-Path $legacyTxRoot "backup\pinned_bopomofo\version.txt"
$legacyTxStageFile = Join-Path $legacyTxRoot "stage\pinned_bopomofo\version.txt"

New-Item -ItemType Directory -Path $methodsRoot, $sourceRoot, $chewingModule, $upstreamModule, $otherModule -Force | Out-Null
New-Item -ItemType Directory -Path (Split-Path -Parent $upstreamUserData), (Split-Path -Parent $fastUserData) -Force | Out-Null
New-Item -ItemType Directory -Path (Split-Path -Parent $legacyTxBackupFile), (Split-Path -Parent $legacyTxStageFile) -Force | Out-Null

Set-Content -LiteralPath (Join-Path $chewingModule "keep.txt") -Value "chewing-intact" -Encoding UTF8
Set-Content -LiteralPath (Join-Path $upstreamModule "keep.txt") -Value "smartpriority-intact" -Encoding UTF8
Set-Content -LiteralPath (Join-Path $otherModule "keep.txt") -Value "other-intact" -Encoding UTF8
Set-Content -LiteralPath $upstreamUserData -Value '{"owner":"pinned"}' -Encoding UTF8
Set-Content -LiteralPath $fastUserData -Value '{"owner":"fast"}' -Encoding UTF8
Set-Content -LiteralPath $legacyTxBackupFile -Value "legacy-upstream-backup" -Encoding UTF8
Set-Content -LiteralPath $legacyTxStageFile -Value "legacy-upstream-stage" -Encoding UTF8
Set-Content -LiteralPath (Join-Path $sourceRoot "version.txt") -Value "0.10.0-first" -Encoding UTF8
Set-Content -LiteralPath $failingCompiler -Value @('@echo off', 'exit /b 1') -Encoding Ascii

function Assert-PreservedFixtures {
    param([string]$Context)
    $checks = @(
        @{ Path = (Join-Path $chewingModule "keep.txt"); Expected = "chewing-intact" },
        @{ Path = (Join-Path $upstreamModule "keep.txt"); Expected = "smartpriority-intact" },
        @{ Path = (Join-Path $otherModule "keep.txt"); Expected = "other-intact" },
        @{ Path = $upstreamUserData; Expected = '{"owner":"pinned"}' },
        @{ Path = $fastUserData; Expected = '{"owner":"fast"}' },
        @{ Path = $legacyTxBackupFile; Expected = "legacy-upstream-backup" },
        @{ Path = $legacyTxStageFile; Expected = "legacy-upstream-stage" }
    )
    foreach ($c in $checks) {
        if (-not (Test-Path -LiteralPath $c.Path -PathType Leaf)) {
            $script:problems += "[$Context] Preserved fixture disappeared: $($c.Path)"
        }
        elseif ((Get-Content -LiteralPath $c.Path -Raw -Encoding UTF8).Trim() -ne $c.Expected) {
            $script:problems += "[$Context] Preserved fixture changed: $($c.Path)"
        }
    }
}

function Reset-FastBopomofoTestModule {
    param([string]$Path, [AllowNull()][object]$Value)
    if (Test-Path -LiteralPath $Path) {
        Remove-Item -LiteralPath $Path -Recurse -Force
    }
    if ($null -ne $Value) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $Path "version.txt") -Value ([string]$Value) -Encoding UTF8
    }
}

function New-FastBopomofoTransactionFixture {
    param(
        [string]$TestRoot,
        [string]$TransactionParent,
        [string]$TargetPath,
        [AllowNull()][object]$BackupValue = $null,
        [AllowNull()][object]$TargetValue = $null,
        [AllowNull()][object]$StageValue = $null,
        [switch]$Committed,
        [switch]$Rollback,
        [switch]$Legacy
    )
    $transactionRoot = Join-Path $TransactionParent (
        ".fastbopomofo-module-update-" + [Guid]::NewGuid().ToString("N")
    )
    New-Item -ItemType Directory -Path $transactionRoot -Force | Out-Null
    if (-not $Legacy) {
        Write-FastBopomofoTransactionManifest `
            -TransactionRoot $transactionRoot -PimeRoot $TestRoot -TargetPath $TargetPath
    }
    if ($null -ne $BackupValue) {
        Reset-FastBopomofoTestModule -Path (Join-Path $transactionRoot "backup\fast_bopomofo") -Value $BackupValue
    }
    if ($null -ne $StageValue) {
        Reset-FastBopomofoTestModule -Path (Join-Path $transactionRoot "stage\fast_bopomofo") -Value $StageValue
    }
    Reset-FastBopomofoTestModule -Path $TargetPath -Value $TargetValue
    if (-not $Legacy) {
        Write-FastBopomofoTransactionMarker -TransactionRoot $transactionRoot -Name "stage.ready"
        if ($Committed) {
            Write-FastBopomofoTransactionMarker -TransactionRoot $transactionRoot -Name "committed"
        }
        if ($Rollback) {
            Write-FastBopomofoTransactionMarker -TransactionRoot $transactionRoot -Name "rollback"
        }
    }
    return $transactionRoot
}

$crashProcess = $null
try {
    # First-time install (target directory does not exist yet).
    Install-FastBopomofoModuleTransaction `
        -SourceDirectory $sourceRoot `
        -TargetDirectory $targetModule `
        -TransactionParent $pythonRoot
    if ((Get-Content -LiteralPath (Join-Path $targetModule "version.txt") -Raw).Trim() -ne "0.10.0-first") {
        $problems += "first-time transaction did not publish the staged module"
    }
    Assert-PreservedFixtures -Context "first-install"

    # Update transaction.
    Set-Content -LiteralPath (Join-Path $sourceRoot "version.txt") -Value "new" -Encoding UTF8
    Install-FastBopomofoModuleTransaction `
        -SourceDirectory $sourceRoot `
        -TargetDirectory $targetModule `
        -TransactionParent $pythonRoot
    if ((Get-Content -LiteralPath (Join-Path $targetModule "version.txt") -Raw).Trim() -ne "new") {
        $problems += "update transaction did not publish the staged module"
    }
    Assert-PreservedFixtures -Context "update"

    # Missing source directory leaves installed module intact.
    $sourceFailed = $false
    try {
        Install-FastBopomofoModuleTransaction `
            -SourceDirectory (Join-Path $testRoot "missing-source") `
            -TargetDirectory $targetModule `
            -TransactionParent $pythonRoot
    }
    catch { $sourceFailed = $true }
    if (-not $sourceFailed -or
        (Get-Content -LiteralPath (Join-Path $targetModule "version.txt") -Raw).Trim() -ne "new") {
        $problems += "a missing source directory changed the installed module"
    }

    # Staged compile failure leaves installed module intact.
    $compilerFailed = $false
    try {
        Install-FastBopomofoModuleTransaction `
            -SourceDirectory $sourceRoot `
            -TargetDirectory $targetModule `
            -TransactionParent $pythonRoot `
            -PythonExecutable $failingCompiler
    }
    catch { $compilerFailed = $true }
    $global:LASTEXITCODE = 0
    if (-not $compilerFailed -or
        (Get-Content -LiteralPath (Join-Path $targetModule "version.txt") -Raw).Trim() -ne "new") {
        $problems += "a staged compile failure changed the installed module"
    }

    # Failed publish rolls back to previous module and cleans up staging dir.
    Set-Content -LiteralPath (Join-Path $sourceRoot "version.txt") -Value "candidate" -Encoding UTF8
    $global:fastBopomofoMoveCount = 0
    function global:Move-Item {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory = $true)][string]$LiteralPath,
            [Parameter(Mandatory = $true)][string]$Destination,
            [switch]$Force
        )
        $global:fastBopomofoMoveCount++
        if ($global:fastBopomofoMoveCount -eq 2) {
            throw "Injected module publish failure"
        }
        Microsoft.PowerShell.Management\Move-Item `
            -LiteralPath $LiteralPath -Destination $Destination -Force:$Force
    }
    $publishFailed = $false
    try {
        Install-FastBopomofoModuleTransaction `
            -SourceDirectory $sourceRoot `
            -TargetDirectory $targetModule `
            -TransactionParent $pythonRoot
    }
    catch {
        $publishFailed = $_.Exception.Message -match 'Injected module publish failure'
    }
    finally {
        Remove-Item Function:\global:Move-Item -ErrorAction SilentlyContinue
    }
    if (-not $publishFailed -or
        (Get-Content -LiteralPath (Join-Path $targetModule "version.txt") -Raw).Trim() -ne "new") {
        $problems += "a failed publish did not restore the previous module"
    }
    if (@(Get-ChildItem -LiteralPath $pythonRoot -Directory -Filter ".fastbopomofo-module-update-*").Count -ne 0) {
        $problems += "completed or rolled-back transactions left staging directories behind"
    }
    Assert-PreservedFixtures -Context "publish-rollback"

    # Cross-process mutex serialization per canonical PIME root.
    $lockNameA = Get-FastBopomofoModuleTransactionMutexName -PimeRoot $testRoot
    $lockNameB = Get-FastBopomofoModuleTransactionMutexName -PimeRoot ($testRoot.ToUpperInvariant())
    $lockNameOther = Get-FastBopomofoModuleTransactionMutexName -PimeRoot ($testRoot + "-other")
    if ($lockNameA -ne $lockNameB -or $lockNameA -eq $lockNameOther) {
        $problems += "module transaction lock names are not stable per canonical PIME root"
    }
    $mutexProbeScript = Join-Path $testRoot "hold-module-lock.ps1"
    $mutexProbeSignal = Join-Path $testRoot "module-lock-held.txt"
    Set-Content -LiteralPath $mutexProbeScript -Value @(
        'param([string]$MutexName, [string]$SignalPath)',
        '$m = [System.Threading.Mutex]::new($false, $MutexName)',
        '$held = $false',
        'try { $held = $m.WaitOne(10000); if ($held) { [IO.File]::WriteAllText($SignalPath, "held"); Start-Sleep -Milliseconds 2500 } }',
        'finally { if ($held) { $m.ReleaseMutex() }; $m.Dispose() }'
    ) -Encoding Ascii
    $powershellExe = Join-Path $env:WINDIR "System32\WindowsPowerShell\v1.0\powershell.exe"
    $probeArguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $mutexProbeScript +
        '" -MutexName "' + $lockNameA + '" -SignalPath "' + $mutexProbeSignal + '"'
    $mutexProbe = Start-Process -FilePath $powershellExe -ArgumentList $probeArguments -PassThru -WindowStyle Hidden
    $probeReady = $false
    for ($waitAttempt = 1; $waitAttempt -le 50; $waitAttempt++) {
        if (Test-Path -LiteralPath $mutexProbeSignal) { $probeReady = $true; break }
        if ($mutexProbe.HasExited) { break }
        Start-Sleep -Milliseconds 100
    }
    $sameRootWasBlocked = $false
    if ($probeReady) {
        try {
            $unexpectedLock = Enter-FastBopomofoModuleTransactionLock -PimeRoot $testRoot -TimeoutMilliseconds 100
            Exit-FastBopomofoModuleTransactionLock -Mutex $unexpectedLock
        }
        catch { $sameRootWasBlocked = $_.Exception.Message -match 'Timed out waiting' }
    }
    $mutexProbe.WaitForExit(10000) | Out-Null
    if (-not $probeReady -or -not $sameRootWasBlocked -or $mutexProbe.ExitCode -ne 0) {
        $problems += "module transactions for the same PIME root are not serialized across processes"
    }

    # Abrupt child process termination after publish before commit.
    Reset-FastBopomofoTestModule -Path $targetModule -Value "old-before-process-crash"
    $crashProbeScript = Join-Path $testRoot "crash-module-update.ps1"
    $crashProbeSignal = Join-Path $testRoot "module-published-before-commit.txt"
    $crashProbeOutput = Join-Path $testRoot "crash-module-update.out.txt"
    $crashProbeError = Join-Path $testRoot "crash-module-update.err.txt"
    Set-Content -LiteralPath $crashProbeScript -Value @(
        'param([string]$HelperPath, [string]$SourcePath, [string]$TargetPath, [string]$TransactionParent, [string]$SignalPath)',
        '$ErrorActionPreference = "Stop"',
        '. $HelperPath',
        'function global:Move-Item {',
        '  [CmdletBinding()]',
        '  param([Parameter(Mandatory=$true)][string]$LiteralPath, [Parameter(Mandatory=$true)][string]$Destination, [switch]$Force)',
        '  Microsoft.PowerShell.Management\Move-Item -LiteralPath $LiteralPath -Destination $Destination -Force:$Force',
        '  if ($LiteralPath -match "\\stage\\fast_bopomofo$") { [IO.File]::WriteAllText($SignalPath, "published", [Text.Encoding]::ASCII); Start-Sleep -Seconds 30 }',
        '}',
        'Install-FastBopomofoModuleTransaction -SourceDirectory $SourcePath -TargetDirectory $TargetPath -TransactionParent $TransactionParent'
    ) -Encoding Ascii
    $crashLockProbe = [System.Threading.Mutex]::new(
        $false, (Get-FastBopomofoModuleTransactionMutexName -PimeRoot $testRoot)
    )
    $crashArguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $crashProbeScript +
        '" -HelperPath "' + $transactionHelper + '" -SourcePath "' + $sourceRoot +
        '" -TargetPath "' + $targetModule + '" -TransactionParent "' + $pythonRoot +
        '" -SignalPath "' + $crashProbeSignal + '"'
    $crashProcess = Start-Process -FilePath $powershellExe -ArgumentList $crashArguments `
        -PassThru -WindowStyle Hidden -RedirectStandardOutput $crashProbeOutput -RedirectStandardError $crashProbeError
    $crashReachedPublish = $false
    for ($waitAttempt = 1; $waitAttempt -le 100; $waitAttempt++) {
        if (Test-Path -LiteralPath $crashProbeSignal) { $crashReachedPublish = $true; break }
        if ($crashProcess.HasExited) { break }
        Start-Sleep -Milliseconds 100
    }
    try {
        if (-not $crashProcess.HasExited) {
            Stop-Process -Id $crashProcess.Id -Force -ErrorAction SilentlyContinue
        }
    }
    catch {}
    $crashProcess.WaitForExit(5000) | Out-Null
    $crashRoots = @(Get-FastBopomofoModuleTransactionRoots -PimeRoot $testRoot)
    $moduleAtCrash = if (Test-Path -LiteralPath (Join-Path $targetModule "version.txt")) {
        (Get-Content -LiteralPath (Join-Path $targetModule "version.txt") -Raw).Trim()
    } else { "" }
    $crashTopologyValid = (
        $crashReachedPublish -and $moduleAtCrash -eq "candidate" -and
        $crashRoots.Count -eq 1 -and
        (Test-Path -LiteralPath (Join-Path $crashRoots[0].FullName "backup\fast_bopomofo")) -and
        -not (Test-Path -LiteralPath (Join-Path $crashRoots[0].FullName "committed"))
    )
    $crashLock = $null
    try {
        $crashLock = Enter-FastBopomofoModuleTransactionLock -PimeRoot $testRoot -TimeoutMilliseconds 3000
        Recover-FastBopomofoModuleTransaction -PimeRoot $testRoot | Out-Null
    }
    catch {
        $problems += "abrupt process termination could not be followed by stale transaction recovery: $($_.Exception.Message)"
    }
    finally {
        if ($null -ne $crashLock) {
            Exit-FastBopomofoModuleTransactionLock -Mutex $crashLock
        }
        $crashLockProbe.Dispose()
    }
    $moduleAfterRecovery = if (Test-Path -LiteralPath (Join-Path $targetModule "version.txt")) {
        (Get-Content -LiteralPath (Join-Path $targetModule "version.txt") -Raw).Trim()
    } else { "" }
    if (-not $crashReachedPublish -or
        $moduleAfterRecovery -ne "old-before-process-crash" -or
        @(Get-FastBopomofoModuleTransactionRoots -PimeRoot $testRoot).Count -ne 0) {
        $crashDetails = if (Test-Path -LiteralPath $crashProbeError) {
            (Get-Content -LiteralPath $crashProbeError -Raw).Trim()
        } else { "" }
        $problems += "a killed installer child was not recovered to the previous module (reached publish=$crashReachedPublish; $crashDetails)"
    }
    if (-not $crashTopologyValid) {
        $problems += "the killed installer child did not stop in the expected published-but-uncommitted filesystem state"
    }
    $retryFailed = $false
    try {
        Install-FastBopomofoModuleTransaction `
            -SourceDirectory $sourceRoot -TargetDirectory $targetModule -TransactionParent $pythonRoot
    }
    catch { $retryFailed = $true }
    if ($retryFailed -or
        (Get-Content -LiteralPath (Join-Path $targetModule "version.txt") -Raw).Trim() -ne "candidate") {
        $problems += "a clean installer retry failed after abandoned-process recovery"
    }

    # Backup-only recovery.
    $recoveryRoot = New-FastBopomofoTransactionFixture `
        -TestRoot $testRoot -TransactionParent $pythonRoot -TargetPath $targetModule `
        -BackupValue "old-backup-only" -StageValue "uncommitted-stage"
    Recover-FastBopomofoModuleTransaction -PimeRoot $testRoot | Out-Null
    if ((Get-Content -LiteralPath (Join-Path $targetModule "version.txt") -Raw).Trim() -ne "old-backup-only" -or
        (Test-Path -LiteralPath $recoveryRoot)) {
        $problems += "backup-only crash recovery did not restore the previous module"
    }

    # Uncommitted target loses to backup.
    $recoveryRoot = New-FastBopomofoTransactionFixture `
        -TestRoot $testRoot -TransactionParent $pythonRoot -TargetPath $targetModule `
        -BackupValue "old-before-commit" -TargetValue "candidate-before-commit"
    Recover-FastBopomofoModuleTransaction -PimeRoot $testRoot | Out-Null
    if ((Get-Content -LiteralPath (Join-Path $targetModule "version.txt") -Raw).Trim() -ne "old-before-commit") {
        $problems += "an uncommitted target incorrectly won over the old backup"
    }

    # Committed target wins over backup during stale cleanup.
    $recoveryRoot = New-FastBopomofoTransactionFixture `
        -TestRoot $testRoot -TransactionParent $pythonRoot -TargetPath $targetModule `
        -BackupValue "old-after-commit" -TargetValue "committed-target" -Committed
    Recover-FastBopomofoModuleTransaction -PimeRoot $testRoot | Out-Null
    if ((Get-Content -LiteralPath (Join-Path $targetModule "version.txt") -Raw).Trim() -ne "committed-target") {
        $problems += "a committed target was rolled back during stale cleanup"
    }

    # Legacy manifest-less FastBopomofo backup restores; orphaned stage is discarded.
    $recoveryRoot = New-FastBopomofoTransactionFixture `
        -TestRoot $testRoot -TransactionParent $pythonRoot -TargetPath $targetModule `
        -BackupValue "legacy-backup" -Legacy
    Reset-FastBopomofoTestModule -Path $targetModule -Value $null
    Recover-FastBopomofoModuleTransaction -PimeRoot $testRoot | Out-Null
    if ((Get-Content -LiteralPath (Join-Path $targetModule "version.txt") -Raw).Trim() -ne "legacy-backup") {
        $problems += "a valid legacy FastBopomofo transaction backup was not restored"
    }
    $recoveryRoot = New-FastBopomofoTransactionFixture `
        -TestRoot $testRoot -TransactionParent $pythonRoot -TargetPath $targetModule `
        -StageValue "orphaned-stage"
    Recover-FastBopomofoModuleTransaction -PimeRoot $testRoot | Out-Null
    if ((Test-Path -LiteralPath $targetModule) -or (Test-Path -LiteralPath $recoveryRoot)) {
        $problems += "an orphaned stage was promoted instead of discarded"
    }

    # Malformed manifest fails closed and preserves evidence.
    $recoveryRoot = New-FastBopomofoTransactionFixture `
        -TestRoot $testRoot -TransactionParent $pythonRoot -TargetPath $targetModule `
        -BackupValue "malformed-backup" -TargetValue "malformed-candidate"
    $badManifestPath = Join-Path $recoveryRoot "manifest.json"
    $badManifest = [IO.File]::ReadAllText($badManifestPath, [Text.Encoding]::UTF8) | ConvertFrom-Json
    $badManifest.productGuid = "00000000-0000-0000-0000-000000000000"
    [IO.File]::WriteAllText($badManifestPath, ($badManifest | ConvertTo-Json -Compress), (New-Object Text.UTF8Encoding($false)))
    $malformedFailed = $false
    try { Recover-FastBopomofoModuleTransaction -PimeRoot $testRoot | Out-Null }
    catch { $malformedFailed = $true }
    if (-not $malformedFailed -or -not (Test-Path -LiteralPath $recoveryRoot) -or
        -not (Test-Path -LiteralPath (Join-Path $recoveryRoot "backup\fast_bopomofo")) -or
        (Get-Content -LiteralPath (Join-Path $targetModule "version.txt") -Raw).Trim() -ne "malformed-candidate") {
        $problems += "a malformed transaction did not fail closed with its evidence preserved"
    }
    Remove-Item -LiteralPath $recoveryRoot -Recurse -Force

    # Failed recovery restore move preserves and identifies the backup.
    $recoveryRoot = New-FastBopomofoTransactionFixture `
        -TestRoot $testRoot -TransactionParent $pythonRoot -TargetPath $targetModule `
        -BackupValue "must-survive-failed-restore" -TargetValue "remove-me"
    function global:Move-Item {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory = $true)][string]$LiteralPath,
            [Parameter(Mandatory = $true)][string]$Destination,
            [switch]$Force
        )
        if ($LiteralPath -match '\\backup\\fast_bopomofo$') {
            throw "Injected recovery restore failure"
        }
        Microsoft.PowerShell.Management\Move-Item `
            -LiteralPath $LiteralPath -Destination $Destination -Force:$Force
    }
    $restoreFailed = $false
    try { Recover-FastBopomofoModuleTransaction -PimeRoot $testRoot | Out-Null }
    catch { $restoreFailed = $_.Exception.Message -match [regex]::Escape((Join-Path $recoveryRoot "backup\fast_bopomofo")) }
    finally { Remove-Item Function:\global:Move-Item -ErrorAction SilentlyContinue }
    if (-not $restoreFailed -or -not (Test-Path -LiteralPath (Join-Path $recoveryRoot "backup\fast_bopomofo"))) {
        $problems += "a failed recovery move did not preserve and identify the backup"
    }

    Assert-PreservedFixtures -Context "after-all-recovery-tests"
}
finally {
    if ($null -ne $crashProcess -and -not $crashProcess.HasExited) {
        Stop-Process -Id $crashProcess.Id -Force -ErrorAction SilentlyContinue
        $crashProcess.WaitForExit(5000) | Out-Null
    }
    Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue
}

# --- 8. Failures must reach the transcript log ---
foreach ($entry in @(
    @{ Name = "install.ps1"; Text = $install },
    @{ Name = "uninstall.ps1"; Text = $uninstall }
)) {
    if ($entry.Text -notmatch '(?s)catch\s*\{[^}]*Write-Output[^}]*\bthrow\b') {
        $problems += "$($entry.Name) must catch, write the error into the transcript, and rethrow"
    }
}

if ($problems.Count -gt 0) {
    throw ("Installer resilience problems:`n  " + ($problems -join "`n  "))
}

Write-Output "PASS: installer preflight, path-scoped shutdown, transactional install/rollback/recovery, and isolation of other IMEs, defaults, and legacy transactions"
