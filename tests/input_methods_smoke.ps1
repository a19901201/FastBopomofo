# Windows 預設輸入法管理模組與狀態頁 UI 煙霧測試（完全隔離）
#
# 全程使用記憶體 mock 取代 Get/Set-WinUserLanguageList、
# Get/Set-WinDefaultInputMethodOverride、New-WinUserLanguageList、
# TIP 登錄檔檢查與通知對話框；並於全域作用域攔截真實 cmdlet，
# 確保任何意外呼叫都會立刻失敗且不異動本機設定。
$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
$panelRoot = Join-Path $root "control_panel"
$modulePath = Join-Path $panelRoot (Join-Path "modules" "10-status.ps1")

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
. (Join-Path $panelRoot "input_methods.ps1")

$failures = New-Object System.Collections.Generic.List[string]
function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { $failures.Add($Message) }
}

$script:realCalls = New-Object System.Collections.Generic.List[string]
function global:Get-WinUserLanguageList {
    $script:realCalls.Add("Get-WinUserLanguageList")
    throw "隔離違規：不應呼叫真實 Get-WinUserLanguageList"
}
function global:Set-WinUserLanguageList {
    param($LanguageList, [switch]$Force)
    $script:realCalls.Add("Set-WinUserLanguageList")
    throw "隔離違規：不應呼叫真實 Set-WinUserLanguageList"
}
function global:Get-WinDefaultInputMethodOverride {
    $script:realCalls.Add("Get-WinDefaultInputMethodOverride")
    throw "隔離違規：不應呼叫真實 Get-WinDefaultInputMethodOverride"
}
function global:Set-WinDefaultInputMethodOverride {
    param([string]$InputTip)
    $script:realCalls.Add("Set-WinDefaultInputMethodOverride")
    throw "隔離違規：不應呼叫真實 Set-WinDefaultInputMethodOverride"
}
function global:New-WinUserLanguageList {
    param([string]$LanguageTag)
    $script:realCalls.Add("New-WinUserLanguageList")
    throw "隔離違規：不應呼叫真實 New-WinUserLanguageList"
}

function New-MockLangList {
    param([object[]]$Entries)
    $list = New-Object "System.Collections.Generic.List[object]"
    foreach ($entry in $Entries) {
        $tips = New-Object "System.Collections.Generic.List[string]"
        foreach ($tipItem in @($entry.Tips)) {
            $tips.Add([string]$tipItem)
        }
        $list.Add([pscustomobject]@{
            LanguageTag     = [string]$entry.Tag
            InputMethodTips = $tips
        })
    }
    return ,$list
}

function New-MockImeHarness {
    param(
        [object[]]$Entries,
        [string]$DefaultOverride = "",
        [bool]$FastRegistered = $true,
        [bool]$ThrowOnRead = $false,
        [bool]$ThrowOnSetList = $false,
        [bool]$ThrowOnSetOverride = $false,
        [string]$NewLangInitialTip = "0404:{11111111-1111-1111-1111-111111111111}{22222222-2222-2222-2222-222222222222}",
        [AllowNull()][scriptblock]$MutateAfterSetList = $null,
        [AllowNull()][scriptblock]$MutateAfterSetOverride = $null
    )
    $c = Get-FastBopomofoInputMethodConstants
    $state = @{
        Languages              = (New-MockLangList -Entries $Entries)
        DefaultOverride        = $DefaultOverride
        FastRegistered         = $FastRegistered
        ThrowOnRead            = $ThrowOnRead
        ThrowOnSetList         = $ThrowOnSetList
        ThrowOnSetOverride     = $ThrowOnSetOverride
        SetListCalls           = 0
        SetOverrideCalls       = 0
        Notices                = (New-Object "System.Collections.Generic.List[string]")
        MutateAfterSetList     = $MutateAfterSetList
        MutateAfterSetOverride = $MutateAfterSetOverride
    }

    $copyMockLangList = {
        param($Source)
        $list = New-Object "System.Collections.Generic.List[object]"
        if ($null -eq $Source) { return ,$list }
        foreach ($entry in $Source) {
            $tips = New-Object "System.Collections.Generic.List[string]"
            if ($null -ne $entry.InputMethodTips) {
                foreach ($tipItem in $entry.InputMethodTips) {
                    $tips.Add([string]$tipItem)
                }
            }
            $list.Add([pscustomobject]@{
                LanguageTag     = [string]$entry.LanguageTag
                InputMethodTips = $tips
            })
        }
        return ,$list
    }

    $fastTip = $c.FastTip
    $ops = New-FastBopomofoInputMethodOps `
        -GetLanguageList ({
            if ($state.ThrowOnRead) { throw "模擬讀取清單失敗" }
            $copied = & $copyMockLangList $state.Languages
            return ,$copied
        }.GetNewClosure()) `
        -SetLanguageList ({
            param($LanguageList)
            if ($state.ThrowOnSetList) { throw "模擬寫入清單失敗" }
            $state.SetListCalls++
            $state.Languages = & $copyMockLangList $LanguageList
            if ($null -ne $state.MutateAfterSetList) {
                & $state.MutateAfterSetList $state
            }
        }.GetNewClosure()) `
        -GetDefaultOverride ({
            if ($state.ThrowOnRead) { throw "模擬讀取預設覆寫失敗" }
            if ([string]::IsNullOrEmpty($state.DefaultOverride)) { return $null }
            return [pscustomobject]@{ InputMethodTip = $state.DefaultOverride }
        }.GetNewClosure()) `
        -SetDefaultOverride ({
            param([string]$InputTip)
            if ($state.ThrowOnSetOverride) { throw "模擬寫入預設覆寫失敗" }
            $state.SetOverrideCalls++
            $state.DefaultOverride = $InputTip
            if ($null -ne $state.MutateAfterSetOverride) {
                & $state.MutateAfterSetOverride $state
            }
        }.GetNewClosure()) `
        -NewLanguageEntry ({
            param([string]$LanguageTag)
            $tips = New-Object "System.Collections.Generic.List[string]"
            if (-not [string]::IsNullOrWhiteSpace($NewLangInitialTip)) {
                $tips.Add($NewLangInitialTip)
            }
            return [pscustomobject]@{ LanguageTag = $LanguageTag; InputMethodTips = $tips }
        }.GetNewClosure()) `
        -TestTipRegistered ({
            param([string]$Tip)
            if (-not [string]::IsNullOrWhiteSpace($Tip) -and
                $Tip.Trim().Equals($fastTip.Trim(), [StringComparison]::OrdinalIgnoreCase)) {
                return [bool]$state.FastRegistered
            }
            return $false
        }.GetNewClosure())

    $notify = {
        param([string]$Message, [string]$Title, [string]$Level)
        $state.Notices.Add("$Title|$Level|$Message")
    }.GetNewClosure()

    return [pscustomobject]@{
        State  = $state
        Ops    = $ops
        Notify = $notify
    }
}

function Find-AllControls {
    param($Parent)
    $items = @()
    foreach ($child in $Parent.Controls) {
        $items += $child
        if ($child.Controls.Count -gt 0) {
            $items += Find-AllControls -Parent $child
        }
    }
    return $items
}

$sandbox = Join-Path ([IO.Path]::GetTempPath()) ("ime-smoke-" + [Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $sandbox -Force | Out-Null
$onClick = [System.Windows.Forms.Control].GetMethod(
    "OnClick",
    [System.Reflection.BindingFlags]::Instance -bor [System.Reflection.BindingFlags]::NonPublic
)

$otherTipA = "0404:{11111111-1111-1111-1111-111111111111}{22222222-2222-2222-2222-222222222222}"
$otherTipB = "0404:{33333333-3333-3333-3333-333333333333}{44444444-4444-4444-4444-444444444444}"

try {
    # 0. 確認控制台已徹底移除所有微軟注音控制功能、狀態、識別碼與回呼
    $consts = Get-FastBopomofoInputMethodConstants
    Assert-True ($consts.FastTip -eq "0404:{35F67E9D-A54D-4177-9697-8B0AB71A9E04}{C9EEDE52-A445-489B-ABEA-A58A16CB90EE}") "FastBopomofo TIP 常數錯誤"
    Assert-True (-not ($consts.PSObject.Properties.Name | Where-Object { $_ -match "^(Ms|Chewing)" })) "常數不應包含微軟注音或新酷音專用識別碼"
    Assert-True ($null -eq (Get-Command Remove-FastBopomofoMicrosoftBopomofo -ErrorAction SilentlyContinue)) "不應存在 Remove-FastBopomofoMicrosoftBopomofo 函式"
    Assert-True ($null -eq (Get-Command Add-FastBopomofoMicrosoftBopomofo -ErrorAction SilentlyContinue)) "不應存在 Add-FastBopomofoMicrosoftBopomofo 函式"

    $probeHarness = New-MockImeHarness -Entries @(@{ Tag = "zh-Hant-TW"; Tips = @($otherTipA) }) -DefaultOverride $otherTipA
    Assert-True (-not $probeHarness.Ops.ContainsKey("Confirm")) "Ops 不應再包含 Confirm 回呼"
    $probeState = Get-FastBopomofoInputMethodState -Ops $probeHarness.Ops
    Assert-True (-not ($probeState.PSObject.Properties.Name | Where-Object { $_ -match "^(Ms|Chewing)" })) "輸入法狀態物件不應包含微軟注音或新酷音專用欄位"

    $forbiddenPatterns = @(
        "Remove-FastBopomofoMicrosoftBopomofo",
        "Add-FastBopomofoMicrosoftBopomofo",
        "RemoveMs",
        "AddMs",
        "B115690A",
        "B2F9C502",
        "微軟注音",
        "新注音"
    )
    foreach ($srcRel in @(
        "control_panel/input_methods.ps1",
        "control_panel/FastBopomofoControlPanel.ps1",
        "control_panel/modules/10-status.ps1"
    )) {
        $srcText = [IO.File]::ReadAllText((Join-Path $root $srcRel))
        foreach ($pat in $forbiddenPatterns) {
            Assert-True ($srcText -notmatch [regex]::Escape($pat)) "$srcRel 不應殘留「$pat」"
        }
    }

    # 1. 已在清單內設為預設 + 保留所有其他鍵盤與語言 + 重複呼叫
    $h1 = New-MockImeHarness -Entries @(
        @{ Tag = "zh-Hant-TW"; Tips = @($otherTipA, $consts.FastTip, $otherTipB) },
        @{ Tag = "en-US"; Tips = @("0409:00000409") }
    ) -DefaultOverride $otherTipA
    $r1 = Set-FastBopomofoAsDefaultInputMethod -Ops $h1.Ops
    Assert-True ($r1.Success -and $r1.StatusCode -eq "APPLIED") "設為預設應成功：$($r1.Message)"
    Assert-True ($h1.State.DefaultOverride -eq $consts.FastTip) "預設覆寫應更新為極速注音"
    Assert-True ($h1.State.SetListCalls -eq 0) "已在清單內時不應重寫語言清單"
    Assert-True (($h1.State.Languages[0].InputMethodTips -join "|") -eq "$otherTipA|$($consts.FastTip)|$otherTipB") "設為預設不應更動原有鍵盤與順序"
    Assert-True (($h1.State.Languages[1].LanguageTag -eq "en-US") -and ($h1.State.Languages[1].InputMethodTips -join "|") -eq "0409:00000409") "設為預設應保留其他語言與鍵盤"
    $r1b = Set-FastBopomofoAsDefaultInputMethod -Ops $h1.Ops
    Assert-True ($r1b.Success -and $r1b.StatusCode -eq "ALREADY_DEFAULT") "重複設為預設應回傳 ALREADY_DEFAULT"

    # 2. 不在清單內設為預設（加入並保留順序與其他鍵盤）
    $h2 = New-MockImeHarness -Entries @(
        @{ Tag = "en-US"; Tips = @("0409:00000409") },
        @{ Tag = "zh-Hant-TW"; Tips = @($otherTipA, $otherTipB) }
    ) -DefaultOverride $otherTipA
    $r2 = Set-FastBopomofoAsDefaultInputMethod -Ops $h2.Ops
    Assert-True ($r2.Success -and $r2.StatusCode -eq "APPLIED") "不在清單時設為預設應加入並成功：$($r2.Message)"
    Assert-True ($h2.State.Languages[0].LanguageTag -eq "en-US") "語言順序必須保留 en-US 在前"
    Assert-True (($h2.State.Languages[1].InputMethodTips -join "|") -eq "$otherTipA|$otherTipB|$($consts.FastTip)") "應保留原有鍵盤與順序並附加極速注音"

    # 3. 只有 zh-TW 時沿用 zh-TW，不重複建立語言
    $h2b = New-MockImeHarness -Entries @(
        @{ Tag = "zh-TW"; Tips = @($otherTipA) }
    ) -DefaultOverride $otherTipA
    $r2b = Set-FastBopomofoAsDefaultInputMethod -Ops $h2b.Ops
    Assert-True ($r2b.Success -and $r2b.StatusCode -eq "APPLIED") "僅有 zh-TW 時應沿用並設為預設：$($r2b.Message)"
    Assert-True ($h2b.State.Languages.Count -eq 1 -and $h2b.State.Languages[0].LanguageTag -eq "zh-TW") "僅有 zh-TW 時不應新增重複語言"
    Assert-True (($h2b.State.Languages[0].InputMethodTips -join "|") -eq "$otherTipA|$($consts.FastTip)") "zh-TW 原有鍵盤應保留"

    # 4. 缺少 zh-Hant-TW / zh-TW 時建立新語言項目並保留原有語言
    $h3 = New-MockImeHarness -Entries @(
        @{ Tag = "en-US"; Tips = @("0409:00000409") }
    ) -DefaultOverride "0409:00000409" -NewLangInitialTip $otherTipA
    $r3 = Set-FastBopomofoAsDefaultInputMethod -Ops $h3.Ops
    Assert-True ($r3.Success -and $r3.StatusCode -eq "APPLIED") "缺少繁中語言時應建立並設為預設：$($r3.Message)"
    Assert-True ($h3.State.Languages.Count -eq 2 -and $h3.State.Languages[0].LanguageTag -eq "en-US") "建立繁中語言後應保留原有 en-US"

    # 5. 未鎖定覆寫但極速注音在第一順位時，仍判定為預設未鎖定並可寫入覆寫
    $h3b = New-MockImeHarness -Entries @(
        @{ Tag = "zh-Hant-TW"; Tips = @($consts.FastTip, $otherTipA) }
    ) -DefaultOverride ""
    $s3b = Get-FastBopomofoInputMethodState -Ops $h3b.Ops
    Assert-True ($s3b.DefaultSummary -eq "預設未鎖定" -and -not $s3b.IsFastDefault) "未鎖定覆寫應顯示預設未鎖定"
    $r3b = Set-FastBopomofoAsDefaultInputMethod -Ops $h3b.Ops
    Assert-True ($r3b.Success -and $r3b.StatusCode -eq "APPLIED" -and $h3b.State.DefaultOverride -eq $consts.FastTip) "預設未鎖定時應可寫入明確覆寫"
    Assert-True (($h3b.State.Languages[0].InputMethodTips -join "|") -eq "$($consts.FastTip)|$otherTipA") "鎖定預設時應保留其他鍵盤"

    # 6. 未註冊極速注音時拒絕設為預設
    $h4 = New-MockImeHarness -Entries @(
        @{ Tag = "zh-Hant-TW"; Tips = @($otherTipA) }
    ) -FastRegistered $false
    $r4 = Set-FastBopomofoAsDefaultInputMethod -Ops $h4.Ops
    Assert-True (-not $r4.Success -and $r4.StatusCode -eq "NOT_REGISTERED") "未註冊時應回傳 NOT_REGISTERED"
    Assert-True ($h4.State.SetOverrideCalls -eq 0) "未註冊時不應寫入預設覆寫"

    # 7. 回讀驗證失敗情境（覆寫未生效、其他鍵盤被刪、原有語言遺失）
    $h5a = New-MockImeHarness -Entries @(
        @{ Tag = "zh-Hant-TW"; Tips = @($consts.FastTip, $otherTipA) }
    ) -DefaultOverride $otherTipA -MutateAfterSetOverride {
        param($st)
        $st.DefaultOverride = $otherTipA
    }
    $r5a = Set-FastBopomofoAsDefaultInputMethod -Ops $h5a.Ops
    Assert-True (-not $r5a.Success -and $r5a.StatusCode -eq "VERIFY_FAILED") "預設覆寫回讀不符應回傳 VERIFY_FAILED"

    $h5b = New-MockImeHarness -Entries @(
        @{ Tag = "zh-Hant-TW"; Tips = @($otherTipA, $otherTipB) }
    ) -DefaultOverride $otherTipA -MutateAfterSetList {
        param($st)
        $st.Languages[0].InputMethodTips.Remove($otherTipB) | Out-Null
    }
    $r5b = Set-FastBopomofoAsDefaultInputMethod -Ops $h5b.Ops
    Assert-True (-not $r5b.Success -and $r5b.StatusCode -eq "VERIFY_FAILED") "寫入時若遺失其他鍵盤應回傳 VERIFY_FAILED"

    $h5c = New-MockImeHarness -Entries @(
        @{ Tag = "en-US"; Tips = @("0409:00000409") },
        @{ Tag = "zh-Hant-TW"; Tips = @($otherTipA) }
    ) -DefaultOverride $otherTipA -MutateAfterSetList {
        param($st)
        $st.Languages.RemoveAt(0)
    }
    $r5c = Set-FastBopomofoAsDefaultInputMethod -Ops $h5c.Ops
    Assert-True (-not $r5c.Success -and $r5c.StatusCode -eq "VERIFY_FAILED") "寫入時若遺失其他語言應回傳 VERIFY_FAILED"

    # 8. 讀寫例外訊息
    $h6r = New-MockImeHarness -Entries @() -ThrowOnRead $true
    $r6r = Set-FastBopomofoAsDefaultInputMethod -Ops $h6r.Ops
    Assert-True (-not $r6r.Success -and $r6r.StatusCode -eq "READ_FAILED" -and $r6r.Message -match "模擬讀取") "讀取失敗應回傳 READ_FAILED 與可理解訊息"

    $h6w = New-MockImeHarness -Entries @(
        @{ Tag = "zh-Hant-TW"; Tips = @($otherTipA) }
    ) -DefaultOverride $otherTipA -ThrowOnSetList $true
    $r6w = Set-FastBopomofoAsDefaultInputMethod -Ops $h6w.Ops
    Assert-True (-not $r6w.Success -and $r6w.StatusCode -eq "FAILED" -and $r6w.Message -match "模擬寫入") "寫入失敗應回傳 FAILED 與可理解訊息"

    # 9. 狀態頁 UI 狀態轉換測試（全 mock、無對話框、僅保留「設為預設」）
    $uiHarness = New-MockImeHarness -Entries @(
        @{ Tag = "en-US"; Tips = @("0409:00000409") },
        @{ Tag = "zh-Hant-TW"; Tips = @($otherTipA, $otherTipB) }
    ) -DefaultOverride $otherTipA

    $uiContext = [pscustomobject]@{
        StateRoot    = $sandbox
        BackupRoot   = Join-Path $sandbox "backups"
        PimeRoot     = $null
        ModuleRoot   = $null
        LauncherPath = Join-Path $sandbox "no-such-launcher.exe"
        CandidateUi  = Join-Path $sandbox "candidate-ui.json"
        PhoneticFix  = Join-Path $sandbox "phonetic-correction.json"
        Autocomplete = Join-Path $sandbox "autocomplete.json"
        UpdateCheck  = Join-Path $sandbox "update-check.json"
        LogsDir      = Join-Path $sandbox "logs"
        PhrasesPath  = Join-Path $sandbox "phrases.json"
        PinsPath     = Join-Path $sandbox "pins.json"
        RestartPime  = { param($p, $cb) [pscustomobject]@{ Success = $true; Message = "mock" } }
        CheckUpdate  = $null
        InputMethods = @{
            Ops        = $uiHarness.Ops
            GetState   = ${function:Get-FastBopomofoInputMethodState}
            SetDefault = ${function:Set-FastBopomofoAsDefaultInputMethod}
            Notify     = $uiHarness.Notify
        }
    }

    $statusDef = & $modulePath
    $statusControl = & $statusDef.Build $uiContext
    try {
        $all = Find-AllControls -Parent $statusControl
        $btnDefault = $all | Where-Object { $_ -is [System.Windows.Forms.Button] -and ($_.Text -eq "設為預設" -or $_.Text -eq "已是預設") } | Select-Object -First 1
        $badButtons = @($all | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Text -match "移除|裝回|微軟注音|新注音" })
        $badLabels = @($all | Where-Object { $_ -is [System.Windows.Forms.Label] -and $_.Text -match "微軟注音|新注音" })
        $grid = $all | Where-Object { $_ -is [System.Windows.Forms.DataGridView] } | Select-Object -First 1

        Assert-True ($null -ne $btnDefault) "狀態頁缺少「設為預設」按鈕"
        Assert-True ($badButtons.Count -eq 0) "狀態頁不應有任何移除／裝回／微軟注音按鈕"
        Assert-True ($badLabels.Count -eq 0) "狀態頁不應有任何微軟注音／新注音標籤"

        if ($btnDefault) {
            Assert-True ($btnDefault.Text -eq "設為預設" -and $btnDefault.Enabled) "初始時「設為預設」應可點"

            $onClick.Invoke($btnDefault, @([EventArgs]::Empty)) | Out-Null
            Assert-True ($btnDefault.Text -eq "已是預設" -and -not $btnDefault.Enabled) "設為預設後應顯示「已是預設」且停用"
            Assert-True ($uiHarness.State.DefaultOverride -eq $consts.FastTip) "UI 設為預設應更新覆寫"
            Assert-True ($uiHarness.State.Languages[0].LanguageTag -eq "en-US") "UI 設為預設應保留其他語言與順序"
            Assert-True (($uiHarness.State.Languages[1].InputMethodTips -join "|") -eq "$otherTipA|$otherTipB|$($consts.FastTip)") "UI 設為預設應保留所有其他鍵盤"
        }

        if ($grid) {
            $rowItems = @(foreach ($row in $grid.Rows) { [string]$row.Cells["item"].Value })
            Assert-True ($rowItems -contains "Windows 預設輸入法") "診斷表格應包含「Windows 預設輸入法」"
            Assert-True (-not ($rowItems | Where-Object { $_ -match "微軟注音|新注音" })) "診斷表格不應包含微軟注音列"
        }
    }
    finally {
        $statusControl.Dispose()
    }

    # 10. 缺少 InputMethods 服務時應安全降級且不呼叫真實 cmdlet
    $noImeContext = $uiContext.PSObject.Copy()
    $noImeContext.InputMethods = $null
    $noImeControl = & $statusDef.Build $noImeContext
    try {
        $allNoIme = Find-AllControls -Parent $noImeControl
        $dBtn = $allNoIme | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Text -eq "設為預設" } | Select-Object -First 1
        Assert-True ($dBtn -and -not $dBtn.Enabled) "缺少元件時「設為預設」應安全停用"
    }
    finally {
        $noImeControl.Dispose()
    }

    Assert-True ($script:realCalls.Count -eq 0) "測試過程中呼叫了真實輸入法 Cmdlet：$($script:realCalls -join ', ')"
}
finally {
    foreach ($cmdName in @(
        "Get-WinUserLanguageList",
        "Set-WinUserLanguageList",
        "Get-WinDefaultInputMethodOverride",
        "Set-WinDefaultInputMethodOverride",
        "New-WinUserLanguageList"
    )) {
        Remove-Item -LiteralPath "function:global:$cmdName" -ErrorAction SilentlyContinue
    }
    Remove-Variable -Name "realCalls" -Scope Script -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $sandbox -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures.Count -gt 0) {
    foreach ($f in $failures) { Write-Output "FAIL: $f" }
    throw "input_methods_smoke 有 $($failures.Count) 項失敗。"
}
Write-Output "PASS: Windows 預設輸入法管理與狀態頁 UI 驗證通過（完全隔離，無微軟注音控制）"
