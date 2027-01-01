# Isolated mock tests for:
#   1. First-install chewing opt-out via Windows Language List API only
#      (no Default User hive mounting, no cross-account edits, no registry
#      renumbering; only first install with no existing PIME and matching
#      interactive user; never removes sole keyboard or pre-existing entries).
#   2. Opt-in "將極速注音設為 Windows 預設輸入法" helper logic, elevation account
#      guard, readback verification, non-rollback failure handling, and
#      FastBopomofo.nsi contract checks.
$ErrorActionPreference = "Stop"

$projectRoot = Split-Path -Parent $PSScriptRoot
$installPath = Join-Path $projectRoot "installer\install.ps1"
$nsiPath = Join-Path $projectRoot "installer\FastBopomofo.nsi"
$installText = [IO.File]::ReadAllText($installPath, [Text.Encoding]::UTF8)
$nsiText = [IO.File]::ReadAllText($nsiPath, [Text.Encoding]::UTF8)

$problems = New-Object System.Collections.Generic.List[string]
function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        $script:problems.Add($Message)
    }
}

function New-MockLanguage {
    param(
        [string]$LanguageTag,
        [string[]]$Tips
    )
    $list = New-Object System.Collections.Generic.List[string]
    foreach ($t in @($Tips)) {
        if ($null -ne $t) { $list.Add($t) }
    }
    return [pscustomobject]@{
        LanguageTag     = $LanguageTag
        InputMethodTips = $list
    }
}

# --- 0. Encoding checks (UTF-8 BOM required for PowerShell 5.1 & Unicode NSIS) ---
foreach ($bomFile in @($installPath, $nsiPath)) {
    $bytes = [IO.File]::ReadAllBytes($bomFile)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    Assert-True $hasBom "Missing UTF-8 BOM: $bomFile"
}

# --- 1. Parse and extract pure functions from installer/install.ps1 ---
$parseErrors = $null
$tokens = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($installPath, [ref]$tokens, [ref]$parseErrors)
Assert-True (-not $parseErrors -or $parseErrors.Count -eq 0) ("install.ps1 parse errors: " + ($parseErrors | ForEach-Object { $_.Message } | Select-Object -First 1))

$functionsToExtract = @(
    "Test-FastBopomofoValidUserProfileSid",
    "Get-FastBopomofoLanguageListChewingSnapshot",
    "Remove-FastBopomofoNewlyAddedChewingFromLanguageList",
    "Resolve-FastBopomofoInteractiveUserSid",
    "Set-FastBopomofoDefaultInputMethod"
)
foreach ($fnName in $functionsToExtract) {
    $fnAst = $ast.Find({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $fnName
    }, $true)
    if ($null -eq $fnAst) {
        throw "installer/install.ps1 is missing function $fnName"
    }
    . ([scriptblock]::Create($fnAst.Extent.Text))
}

$textServiceGuid = "{35F67E9D-A54D-4177-9697-8B0AB71A9E04}"
$chewingTip = "0404:$textServiceGuid{F80736AA-28DB-423A-92C9-5540F501C939}"
$fastTip = "0404:$textServiceGuid{C9EEDE52-A445-489B-ABEA-A58A16CB90EE}"
$msBopomofoTip = "0404:{B115690A-EA02-48D5-A231-E3578D2FDF80}{B2F9C502-1742-11D4-9790-0080C882687E}"
$otherTip = "0404:{11111111-1111-1111-1111-111111111111}{22222222-2222-2222-2222-222222222222}"
$sidUser = "S-1-5-21-1000-2000-3000-1001"
$sidAdmin = "S-1-5-21-1000-2000-3000-1002"

# --- 2. SID validation tests ---
Assert-True (Test-FastBopomofoValidUserProfileSid -SidName $sidUser) "Valid domain/local SID rejected"
Assert-True (Test-FastBopomofoValidUserProfileSid -SidName "S-1-12-1-1000-2000-3000-4000") "Valid Entra ID SID rejected"
Assert-True (-not (Test-FastBopomofoValidUserProfileSid -SidName "S-1-5-18")) "SYSTEM SID should be rejected"
Assert-True (-not (Test-FastBopomofoValidUserProfileSid -SidName "S-1-5-19")) "LOCAL SERVICE SID should be rejected"
Assert-True (-not (Test-FastBopomofoValidUserProfileSid -SidName "S-1-5-20")) "NETWORK SERVICE SID should be rejected"
Assert-True (-not (Test-FastBopomofoValidUserProfileSid -SidName "${sidUser}_Classes")) "_Classes SID should be rejected"
Assert-True (-not (Test-FastBopomofoValidUserProfileSid -SidName ".DEFAULT")) ".DEFAULT should be rejected"
Assert-True (-not (Test-FastBopomofoValidUserProfileSid -SidName "")) "Empty SID should be rejected"

# --- 3. Language List chewing snapshot tests (mocked, no real Windows API) ---
$snapClean = Get-FastBopomofoLanguageListChewingSnapshot -ChewingTip $chewingTip -LanguageList @(
    (New-MockLanguage -LanguageTag "zh-Hant-TW" -Tips @($msBopomofoTip)),
    (New-MockLanguage -LanguageTag "en-US" -Tips @("0409:00000409"))
)
Assert-True ($snapClean.Succeeded -and $snapClean.PresentTags.Count -eq 0) "Clean snapshot should succeed with no chewing tags"

$snapExisting = Get-FastBopomofoLanguageListChewingSnapshot -ChewingTip $chewingTip -LanguageList @(
    (New-MockLanguage -LanguageTag "zh-Hant-TW" -Tips @($msBopomofoTip, $chewingTip.ToLowerInvariant())),
    (New-MockLanguage -LanguageTag "zh-TW" -Tips @($chewingTip)),
    (New-MockLanguage -LanguageTag "en-US" -Tips @($chewingTip))
)
Assert-True ($snapExisting.Succeeded -and $snapExisting.PresentTags.Contains("zh-Hant-TW") -and $snapExisting.PresentTags.Contains("zh-TW")) "Snapshot missed existing chewing tags"
Assert-True (-not $snapExisting.PresentTags.Contains("en-US")) "Snapshot should ignore non-zh-TW language tags"

$snapFailed = Get-FastBopomofoLanguageListChewingSnapshot -ChewingTip $chewingTip -GetLanguageList { throw "simulated list failure" }
Assert-True (-not $snapFailed.Succeeded -and $null -eq $snapFailed.PresentTags -and $snapFailed.Error -match "simulated list failure") "Failed snapshot must fail closed with Succeeded=false"

# --- 4. Language List chewing removal tests (mocked) ---
# 4a. First install without PIME + same account + newly added chewing -> removed, order preserved
$langsNew = @(
    (New-MockLanguage -LanguageTag "zh-Hant-TW" -Tips @($msBopomofoTip, $chewingTip, $otherTip)),
    (New-MockLanguage -LanguageTag "zh-TW" -Tips @($msBopomofoTip, $chewingTip))
)
$resNew = Remove-FastBopomofoNewlyAddedChewingFromLanguageList `
    -Languages $langsNew -ChewingTip $chewingTip -Snapshot $snapClean `
    -IsFirstInstallWithoutPime $true -CurrentUserSid $sidUser -InteractiveUserSid $sidUser
Assert-True ($resNew.Changed -and ($resNew.RemovedTags -contains "zh-Hant-TW") -and ($resNew.RemovedTags -contains "zh-TW")) "Newly added chewing should be removed for both zh-Hant-TW and zh-TW"
Assert-True (($langsNew[0].InputMethodTips -join ",") -eq "$msBopomofoTip,$otherTip") "Remaining IMEs and their order must be preserved"
Assert-True (($langsNew[1].InputMethodTips -join ",") -eq "$msBopomofoTip") "zh-TW remaining IME must be preserved"

# 4b. Pre-existing chewing -> preserved
$langsPre = @(
    (New-MockLanguage -LanguageTag "zh-Hant-TW" -Tips @($msBopomofoTip, $chewingTip, $otherTip))
)
$resPre = Remove-FastBopomofoNewlyAddedChewingFromLanguageList `
    -Languages $langsPre -ChewingTip $chewingTip -Snapshot $snapExisting `
    -IsFirstInstallWithoutPime $true -CurrentUserSid $sidUser -InteractiveUserSid $sidUser
Assert-True (-not $resPre.Changed -and ($langsPre[0].InputMethodTips -contains $chewingTip)) "Pre-existing chewing must be preserved"
Assert-True ($resPre.SkippedReasons -contains "zh-Hant-TW:preexisting") "Expected preexisting skip reason"

# 4c. Sole keyboard guard -> NEVER delete the sole keyboard entry
$langsSole = @(
    (New-MockLanguage -LanguageTag "zh-Hant-TW" -Tips @($chewingTip))
)
$resSole = Remove-FastBopomofoNewlyAddedChewingFromLanguageList `
    -Languages $langsSole -ChewingTip $chewingTip -Snapshot $snapClean `
    -IsFirstInstallWithoutPime $true -CurrentUserSid $sidUser -InteractiveUserSid $sidUser
Assert-True (-not $resSole.Changed -and $langsSole[0].InputMethodTips.Count -eq 1 -and $langsSole[0].InputMethodTips[0] -eq $chewingTip) "Must never delete the sole keyboard/IME entry"
Assert-True ($resSole.SkippedReasons -contains "zh-Hant-TW:sole_keyboard") "Expected sole_keyboard skip reason"

# 4d. Existing PIME / update -> preserved
$langsUpgrade = @(
    (New-MockLanguage -LanguageTag "zh-Hant-TW" -Tips @($msBopomofoTip, $chewingTip))
)
$resUpgrade = Remove-FastBopomofoNewlyAddedChewingFromLanguageList `
    -Languages $langsUpgrade -ChewingTip $chewingTip -Snapshot $snapClean `
    -IsFirstInstallWithoutPime $false -CurrentUserSid $sidUser -InteractiveUserSid $sidUser
Assert-True (-not $resUpgrade.Changed -and ($langsUpgrade[0].InputMethodTips -contains $chewingTip)) "Existing PIME / upgrade must never remove chewing"
Assert-True ($resUpgrade.SkippedReasons -contains "existing_pime") "Expected existing_pime skip reason"

# 4e. Different or unknown interactive account -> preserved
$langsDiff = @(
    (New-MockLanguage -LanguageTag "zh-Hant-TW" -Tips @($msBopomofoTip, $chewingTip))
)
$resDiff = Remove-FastBopomofoNewlyAddedChewingFromLanguageList `
    -Languages $langsDiff -ChewingTip $chewingTip -Snapshot $snapClean `
    -IsFirstInstallWithoutPime $true -CurrentUserSid $sidAdmin -InteractiveUserSid $sidUser
Assert-True (-not $resDiff.Changed -and ($langsDiff[0].InputMethodTips -contains $chewingTip)) "Different account must never remove chewing"
Assert-True ($resDiff.SkippedReasons -contains "different_or_unknown_account") "Expected different_or_unknown_account skip reason"

$resUnk = Remove-FastBopomofoNewlyAddedChewingFromLanguageList `
    -Languages $langsDiff -ChewingTip $chewingTip -Snapshot $snapClean `
    -IsFirstInstallWithoutPime $true -CurrentUserSid $sidUser -InteractiveUserSid $null
Assert-True (-not $resUnk.Changed -and ($langsDiff[0].InputMethodTips -contains $chewingTip)) "Unknown interactive user must never remove chewing"

# 4f. Snapshot unavailable / failed -> preserved
$resBadSnap = Remove-FastBopomofoNewlyAddedChewingFromLanguageList `
    -Languages $langsDiff -ChewingTip $chewingTip -Snapshot $snapFailed `
    -IsFirstInstallWithoutPime $true -CurrentUserSid $sidUser -InteractiveUserSid $sidUser
Assert-True (-not $resBadSnap.Changed -and ($langsDiff[0].InputMethodTips -contains $chewingTip)) "Failed snapshot must preserve chewing"
Assert-True ($resBadSnap.SkippedReasons -contains "snapshot_unavailable") "Expected snapshot_unavailable skip reason"

# --- 5. Interactive user SID resolution tests (mocked) ---
$rSingle = Resolve-FastBopomofoInteractiveUserSid -SessionId 1 -GetSessionExplorerOwnerSids { @($sidUser) }
Assert-True ($rSingle.Sid -eq $sidUser -and [string]::IsNullOrEmpty($rSingle.Error)) "Single valid SID resolution failed"

$rDup = Resolve-FastBopomofoInteractiveUserSid -SessionId 1 -GetSessionExplorerOwnerSids { @($sidUser, $sidUser.ToUpperInvariant()) }
Assert-True ($rDup.Sid -eq $sidUser) "Duplicate identical SIDs should deduplicate cleanly"

$rNone = Resolve-FastBopomofoInteractiveUserSid -SessionId 1 -GetSessionExplorerOwnerSids { @() }
Assert-True ($null -eq $rNone.Sid -and -not [string]::IsNullOrEmpty($rNone.Error)) "Empty explorer list should return null SID with error"

$rMulti = Resolve-FastBopomofoInteractiveUserSid -SessionId 1 -GetSessionExplorerOwnerSids { @($sidUser, $sidAdmin) }
Assert-True ($null -eq $rMulti.Sid -and -not [string]::IsNullOrEmpty($rMulti.Error)) "Multiple distinct SIDs should fail closed"

$rSysOnly = Resolve-FastBopomofoInteractiveUserSid -SessionId 1 -GetSessionExplorerOwnerSids { @("S-1-5-18") }
Assert-True ($null -eq $rSysOnly.Sid) "SYSTEM-only owner should not be accepted as interactive user"

# --- 6. Set-FastBopomofoDefaultInputMethod tests with readback verification (mocked) ---
$tempRoot = Join-Path ([IO.Path]::GetTempPath()) ("fastbopomofo-ime-smoke-" + [Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
try {
    $resultFile = Join-Path $tempRoot "default_ime_result.txt"
    $script:applyCalls = New-Object System.Collections.Generic.List[string]
    $script:readbackCalls = 0
    $mockApply = { param($tipArg) $script:applyCalls.Add([string]$tipArg) }
    $mockGetMatch = { $script:readbackCalls++; return [pscustomobject]@{ InputMethodTip = $fastTip } }
    $mockGetMatchLower = { $script:readbackCalls++; return [pscustomobject]@{ InputMethodTip = $fastTip.ToLowerInvariant() } }
    $mockGetMismatch = { $script:readbackCalls++; return [pscustomobject]@{ InputMethodTip = $msBopomofoTip } }
    $mockGetNull = { $script:readbackCalls++; return $null }
    $mockGetThrow = { $script:readbackCalls++; throw "simulated readback error" }

    # 6a. Same account + registered + readback matches -> APPLIED
    $outApplied = Set-FastBopomofoDefaultInputMethod `
        -InputTip $fastTip -CurrentUserSid $sidUser -InteractiveUserSid $sidUser `
        -TipRegistered $true -ApplyOverride $mockApply -GetOverride $mockGetMatch -ResultFile $resultFile
    Assert-True ($outApplied.Applied -and $outApplied.StatusCode -eq "APPLIED") "Expected APPLIED when readback matches"
    Assert-True ($script:applyCalls.Count -eq 1 -and $script:applyCalls[0] -eq $fastTip) "Expected ApplyOverride called once with fastTip"
    Assert-True ($script:readbackCalls -eq 1) "Expected GetOverride readback called once"
    Assert-True ([IO.File]::ReadAllText($resultFile, [Text.Encoding]::ASCII) -ceq "APPLIED") "Result file should contain exact ASCII token APPLIED"

    # 6b. Readback matches case-insensitively -> APPLIED
    $outLower = Set-FastBopomofoDefaultInputMethod `
        -InputTip $fastTip -CurrentUserSid $sidUser -InteractiveUserSid $sidUser `
        -TipRegistered $true -ApplyOverride $mockApply -GetOverride $mockGetMatchLower -ResultFile $resultFile
    Assert-True ($outLower.Applied -and $outLower.StatusCode -eq "APPLIED") "Expected APPLIED for case-insensitive readback match"

    # 6c. Readback mismatch -> FAILED, non-rollback
    $outMismatch = Set-FastBopomofoDefaultInputMethod `
        -InputTip $fastTip -CurrentUserSid $sidUser -InteractiveUserSid $sidUser `
        -TipRegistered $true -ApplyOverride $mockApply -GetOverride $mockGetMismatch -ResultFile $resultFile
    Assert-True (-not $outMismatch.Applied -and $outMismatch.StatusCode -eq "FAILED") "Expected FAILED on readback mismatch"
    Assert-True ($outMismatch.Message -match "讀回驗證" -and $outMismatch.Message -match "不會回滾") "Mismatch message must mention readback and non-rollback"
    Assert-True ([IO.File]::ReadAllText($resultFile, [Text.Encoding]::ASCII) -ceq "FAILED") "Result file should contain FAILED on mismatch"

    # 6d. Readback null/empty -> FAILED
    $outNull = Set-FastBopomofoDefaultInputMethod `
        -InputTip $fastTip -CurrentUserSid $sidUser -InteractiveUserSid $sidUser `
        -TipRegistered $true -ApplyOverride $mockApply -GetOverride $mockGetNull -ResultFile $resultFile
    Assert-True (-not $outNull.Applied -and $outNull.StatusCode -eq "FAILED") "Expected FAILED on empty readback"

    # 6e. Readback throws -> FAILED, non-rollback
    $outReadThrow = Set-FastBopomofoDefaultInputMethod `
        -InputTip $fastTip -CurrentUserSid $sidUser -InteractiveUserSid $sidUser `
        -TipRegistered $true -ApplyOverride $mockApply -GetOverride $mockGetThrow -ResultFile $resultFile
    Assert-True (-not $outReadThrow.Applied -and $outReadThrow.StatusCode -eq "FAILED") "Expected FAILED when readback throws"
    Assert-True ($outReadThrow.Message -match "simulated readback error" -and $outReadThrow.Message -match "不會回滾") "Readback error message must preserve detail and non-rollback"

    # 6f. Different account -> refused, neither apply nor readback called
    $script:applyCalls.Clear()
    $script:readbackCalls = 0
    $outDiff = Set-FastBopomofoDefaultInputMethod `
        -InputTip $fastTip -CurrentUserSid $sidAdmin -InteractiveUserSid $sidUser `
        -TipRegistered $true -ApplyOverride $mockApply -GetOverride $mockGetMatch -ResultFile $resultFile
    Assert-True (-not $outDiff.Applied -and $outDiff.StatusCode -eq "DIFFERENT_ACCOUNT") "Expected DIFFERENT_ACCOUNT when admin differs from interactive user"
    Assert-True ($script:applyCalls.Count -eq 0 -and $script:readbackCalls -eq 0) "Must NOT apply or read back when accounts differ"
    Assert-True ($outDiff.Message -match "設定" -and $outDiff.Message -match "預設輸入法的覆寫") "DIFFERENT_ACCOUNT message must include manual instructions"
    Assert-True ([IO.File]::ReadAllText($resultFile, [Text.Encoding]::ASCII) -ceq "DIFFERENT_ACCOUNT") "Result file should contain DIFFERENT_ACCOUNT"

    # 6g. Unknown / ambiguous interactive user -> refused
    $outUnknown = Set-FastBopomofoDefaultInputMethod `
        -InputTip $fastTip -CurrentUserSid $sidUser -InteractiveUserSid $null -InteractiveSidError "ambiguous" `
        -TipRegistered $true -ApplyOverride $mockApply -GetOverride $mockGetMatch -ResultFile $resultFile
    Assert-True (-not $outUnknown.Applied -and $outUnknown.StatusCode -eq "UNKNOWN_INTERACTIVE_USER") "Expected UNKNOWN_INTERACTIVE_USER when interactive SID is null"
    Assert-True ($script:applyCalls.Count -eq 0 -and $script:readbackCalls -eq 0) "Must NOT apply or read back when interactive user is unknown"

    # 6h. Tip not registered -> refused
    $outNotReg = Set-FastBopomofoDefaultInputMethod `
        -InputTip $fastTip -CurrentUserSid $sidUser -InteractiveUserSid $sidUser `
        -TipRegistered $false -ApplyOverride $mockApply -GetOverride $mockGetMatch -ResultFile $resultFile
    Assert-True (-not $outNotReg.Applied -and $outNotReg.StatusCode -eq "NOT_REGISTERED") "Expected NOT_REGISTERED when TipRegistered is false"
    Assert-True ($script:applyCalls.Count -eq 0 -and $script:readbackCalls -eq 0) "Must NOT apply or read back before registration completes"

    # 6i. ApplyOverride throws -> caught cleanly, no rollback exception, FAILED written
    $outFail = Set-FastBopomofoDefaultInputMethod `
        -InputTip $fastTip -CurrentUserSid $sidUser -InteractiveUserSid $sidUser `
        -TipRegistered $true -ApplyOverride { throw "simulated API error" } -GetOverride $mockGetMatch -ResultFile $resultFile
    Assert-True (-not $outFail.Applied -and $outFail.StatusCode -eq "FAILED") "Expected FAILED when ApplyOverride throws"
    Assert-True ($outFail.Message -match "simulated API error" -and $outFail.Message -match "不會回滾") "FAILED message must preserve error and state install will not roll back"
}
finally {
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# --- 7. Static wiring & banned cross-account/hive checks in installer/install.ps1 ---
$snapshotIdx = $installText.IndexOf('Get-FastBopomofoLanguageListChewingSnapshot')
$pimeRunIdx = $installText.IndexOf('Start-Process -FilePath $pimeInstaller -ArgumentList "/S"')
$regsvrIdx = $installText.IndexOf('SysWOW64\regsvr32.exe')
$clearIdx = $installText.IndexOf('Remove-FastBopomofoNewlyAddedChewingFromLanguageList `')
$setLangIdx = $installText.IndexOf('Set-WinUserLanguageList -LanguageList $languages -Force')
$defaultIdx = $installText.IndexOf('Set-FastBopomofoDefaultInputMethod `')
Assert-True ($snapshotIdx -gt 0 -and $snapshotIdx -lt $pimeRunIdx -and $pimeRunIdx -lt $regsvrIdx -and $regsvrIdx -lt $clearIdx -and $clearIdx -lt $setLangIdx -and $setLangIdx -lt $defaultIdx) "Snapshot/PIME/regsvr32/language-list-cleanup/Set-WinUserLanguageList/default-IME ordering is wrong"
Assert-True ($installText -match 'if\s*\(\(-not\s+\$hadExistingPime\)\s+-and\s+\$isSameInteractiveAccount\)') "Snapshot must only run on first install without existing PIME and matching interactive account"
Assert-True ($installText -match 'Get-WinDefaultInputMethodOverride') "Set-FastBopomofoDefaultInputMethod must verify default IME readback"

$removedTokens = @(
    "reg.exe",
    "ntuser.dat",
    "RegistryHive]::Users",
    "__FastBopomofo_DefaultUser",
    "Resolve-FastBopomofoDefaultUserHivePath",
    "Invoke-FastBopomofoWithDefaultUserHive",
    "Get-FastBopomofoUserProfileTipPresence",
    "Remove-FastBopomofoNewlyAddedProfileTip",
    "Get-FastBopomofoChewingPresenceSnapshot",
    "Clear-FastBopomofoNewlyAddedChewing"
)
foreach ($token in $removedTokens) {
    Assert-True ($installText.IndexOf($token, [StringComparison]::OrdinalIgnoreCase) -lt 0) "Forbidden removed hive/cross-account token still present in install.ps1: '$token'"
}
Assert-True ($installText -notmatch 'input_methods\\chewing') "install.ps1 must not reference input_methods\\chewing"

# --- 8. FastBopomofo.nsi contract checks ---
Assert-True ($nsiText -match '!include\s+"nsDialogs\.nsh"') "FastBopomofo.nsi must include nsDialogs.nsh"
$dirPageIdx = $nsiText.IndexOf('!insertmacro MUI_PAGE_DIRECTORY')
$customPageIdx = $nsiText.IndexOf('Page custom FastBopomofoOptionsPageCreate FastBopomofoOptionsPageLeave')
$instFilesIdx = $nsiText.IndexOf('!insertmacro MUI_PAGE_INSTFILES')
Assert-True ($dirPageIdx -gt 0 -and $customPageIdx -gt $dirPageIdx -and $customPageIdx -lt $instFilesIdx) "Custom options page must appear between Directory and InstFiles pages"
Assert-True ($nsiText -match '\$\{NSD_CreateCheckbox\}[^"\r\n]*"將極速注音設為 Windows 預設輸入法"') "Checkbox text must match '將極速注音設為 Windows 預設輸入法'"
Assert-True ($nsiText -match '(?s)Function\s+\.onInit.*?\$\{If\}\s+\$\{Silent\}.*?StrCpy\s+\$SetAsDefaultInputMethod\s+\$\{BST_UNCHECKED\}.*?\$\{Else\}.*?StrCpy\s+\$SetAsDefaultInputMethod\s+\$\{BST_CHECKED\}') ".onInit must default checkbox to BST_CHECKED interactively and BST_UNCHECKED silently"
Assert-True ($nsiText -match '(?s)Function\s+FastBopomofoOptionsPageCreate.*?\$\{If\}\s+\$\{Silent\}\s+Abort') "Options page must abort when Silent"
Assert-True ($nsiText -match '\$\{NSD_SetState\}\s+\$DefaultImeCheckbox\s+\$SetAsDefaultInputMethod') "Options page must restore saved checkbox state"
Assert-True ($nsiText -match '\$\{NSD_OnClick\}\s+\$DefaultImeCheckbox\s+FastBopomofoOnDefaultImeToggle') "Options page must save checkbox state on click so Back preserves user selection"
Assert-True ($nsiText -match '(?s)Function\s+FastBopomofoOnDefaultImeToggle.*?\$\{NSD_GetState\}\s+\$DefaultImeCheckbox\s+\$SetAsDefaultInputMethod') "OnClick handler must persist checkbox state"
Assert-True ($nsiText -match '(?s)\$\{IfNot\}\s+\$\{Silent\}\s+\$\{If\}\s+\$SetAsDefaultInputMethod\s+==\s+\$\{BST_CHECKED\}\s+StrCpy\s+\$2\s+''\s+-SetAsDefaultInputMethod\s+-DefaultInputMethodResultFile\s+"\$3"''') "SEC_MAIN must pass -SetAsDefaultInputMethod only when not silent and checked"
foreach ($statusToken in @("DIFFERENT_ACCOUNT", "UNKNOWN_INTERACTIVE_USER", "NOT_REGISTERED", "FAILED", "APPLIED")) {
    Assert-True ($nsiText.Contains("`"$statusToken`"")) "FastBopomofo.nsi must handle default IME result token '$statusToken'"
}
Assert-True ($nsiText -match '(?s)DIFFERENT_ACCOUNT.*?MessageBox\s+MB_ICONEXCLAMATION\|MB_OK') "NSIS warning dialog for default IME failure must be non-fatal MB_ICONEXCLAMATION|MB_OK without Abort"

if ($problems.Count -gt 0) {
    throw ("Chewing opt-out / default IME smoke test failed:`n  " + ($problems -join "`n  "))
}

Write-Output "PASS: language-list-only chewing opt-out, interactive default-IME opt-in/account guard/readback/non-rollback, and FastBopomofo.nsi contract checks"
