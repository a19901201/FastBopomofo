# Windows 輸入法管理（僅限當前使用者）
#
# 僅提供單一操作：
#   - 讀取與設定極速注音為 Windows 預設輸入法覆寫
#
# 已於 Windows 登錄檔 HKLM\SOFTWARE\Microsoft\CTF\TIP 核實之官方 TIP：
#   - 極速注音（FastBopomofo）：
#       0404:{35F67E9D-A54D-4177-9697-8B0AB71A9E04}{C9EEDE52-A445-489B-ABEA-A58A16CB90EE}
#
# 安全原則：
#   - 僅透過 WinInternational Cmdlet 異動當前使用者設定，不卸載任何系統組件，
#     不寫入 HKLM，不碰觸 %APPDATA%\FastBopomofo 個人資料。
#   - 不控制、不新增、不移除任何其他輸入法；保留既有語言、順序與鍵盤。
#   - 每次寫入後立即回讀驗證；失敗回傳可理解的繁體中文說明。

function Get-FastBopomofoInputMethodConstants {
    $fastTextService = "{35F67E9D-A54D-4177-9697-8B0AB71A9E04}"
    $fastProfile = "{C9EEDE52-A445-489B-ABEA-A58A16CB90EE}"

    return [pscustomobject]@{
        FastTextServiceGuid       = $fastTextService
        FastProfileGuid           = $fastProfile
        FastTip                   = "0404:$fastTextService$fastProfile"
        PreferredLocale           = "zh-Hant-TW"
        FallbackLocale            = "zh-TW"
        ManualDefaultInstructions = "請開啟 Windows「設定」→「時間與語言」→「輸入」→「進階鍵盤設定」→「預設輸入法的覆寫」，手動選擇「極速注音」。"
    }
}

function ConvertFrom-FastBopomofoTipString {
    param([AllowNull()][string]$Tip)
    if ([string]::IsNullOrWhiteSpace($Tip)) { return $null }
    $trimmed = $Tip.Trim()
    $m = [regex]::Match($trimmed, '^([0-9A-Fa-f]{4}):(\{[0-9A-Fa-f\-]{36}\})(\{[0-9A-Fa-f\-]{36}\})$')
    if (-not $m.Success) { return $null }
    $langIdHex = "0x0000" + $m.Groups[1].Value.ToUpperInvariant()
    return [pscustomobject]@{
        LangIdHex       = $langIdHex
        TextServiceGuid = $m.Groups[2].Value.ToUpperInvariant()
        ProfileGuid     = $m.Groups[3].Value.ToUpperInvariant()
    }
}

function Test-FastBopomofoTipRegisteredInRegistry {
    param([Parameter(Mandatory = $true)][string]$Tip)
    $parsed = ConvertFrom-FastBopomofoTipString -Tip $Tip
    if ($null -eq $parsed) { return $false }
    $subPath = "SOFTWARE\Microsoft\CTF\TIP\$($parsed.TextServiceGuid)\LanguageProfile\$($parsed.LangIdHex)\$($parsed.ProfileGuid)"
    foreach ($viewName in @("Registry64", "Registry32")) {
        $baseKey = $null
        $profileKey = $null
        try {
            $baseKey = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
                [Microsoft.Win32.RegistryHive]::LocalMachine,
                $viewName
            )
            $profileKey = $baseKey.OpenSubKey($subPath, $false)
            if ($null -ne $profileKey) {
                return $true
            }
        }
        catch { }
        finally {
            if ($null -ne $profileKey) { try { $profileKey.Dispose() } catch { } }
            if ($null -ne $baseKey) { try { $baseKey.Dispose() } catch { } }
        }
    }
    return $false
}

function Test-FastBopomofoTipEquals {
    param(
        [AllowNull()][string]$Left,
        [AllowNull()][string]$Right
    )
    if ([string]::IsNullOrWhiteSpace($Left) -or [string]::IsNullOrWhiteSpace($Right)) {
        return $false
    }
    return $Left.Trim().Equals($Right.Trim(), [StringComparison]::OrdinalIgnoreCase)
}

function ConvertTo-FastBopomofoItemArray {
    param([AllowNull()]$Value)
    $items = New-Object System.Collections.Generic.List[object]
    if ($null -eq $Value) {
        return $items.ToArray()
    }
    if ($Value -is [System.Collections.IEnumerable] -and $Value -isnot [string]) {
        foreach ($entry in $Value) {
            $items.Add($entry)
        }
    }
    else {
        $items.Add($Value)
    }
    return $items.ToArray()
}

function Copy-FastBopomofoLanguageSnapshot {
    param([AllowNull()]$LanguageList)
    $rows = New-Object System.Collections.Generic.List[object]
    if ($null -eq $LanguageList) {
        return $rows.ToArray()
    }
    foreach ($lang in @(ConvertTo-FastBopomofoItemArray -Value $LanguageList)) {
        if ($null -eq $lang) { continue }
        $tips = New-Object System.Collections.Generic.List[string]
        if ($null -ne $lang.InputMethodTips) {
            foreach ($tipItem in @(ConvertTo-FastBopomofoItemArray -Value $lang.InputMethodTips)) {
                $tipText = ([string]$tipItem).Trim()
                if (-not [string]::IsNullOrEmpty($tipText)) {
                    $tips.Add($tipText)
                }
            }
        }
        $rows.Add([pscustomobject]@{
            LanguageTag = ([string]$lang.LanguageTag).Trim()
            Tips        = $tips.ToArray()
        })
    }
    return $rows.ToArray()
}

function Test-FastBopomofoPreservedLanguages {
    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][object[]]$BeforeSnapshot,
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][object[]]$AfterSnapshot,
        [string]$AllowedAddedTip = "",
        [string]$AllowNewLanguageTag = ""
    )

    $beforeTags = @($BeforeSnapshot | ForEach-Object { [string]$_.LanguageTag })
    $afterTags = @($AfterSnapshot | ForEach-Object { [string]$_.LanguageTag })

    $afterFilteredTags = New-Object System.Collections.Generic.List[string]
    foreach ($tag in $afterTags) {
        $isAllowedNew = (
            -not [string]::IsNullOrWhiteSpace($AllowNewLanguageTag) -and
            $tag.Equals($AllowNewLanguageTag, [StringComparison]::OrdinalIgnoreCase) -and
            -not ($beforeTags | Where-Object { $_.Equals($tag, [StringComparison]::OrdinalIgnoreCase) })
        )
        if (-not $isAllowedNew) {
            $afterFilteredTags.Add($tag)
        }
    }

    if ($afterFilteredTags.Count -ne $beforeTags.Count) {
        return [pscustomobject]@{
            Ok     = $false
            Reason = "語言清單數量改變（原本 $($beforeTags.Count) 項，回讀為 $($afterTags.Count) 項）。"
        }
    }
    for ($i = 0; $i -lt $beforeTags.Count; $i++) {
        if (-not $beforeTags[$i].Equals($afterFilteredTags[$i], [StringComparison]::OrdinalIgnoreCase)) {
            return [pscustomobject]@{
                Ok     = $false
                Reason = "語言清單順序或內容改變（預期「$($beforeTags[$i])」，實際「$($afterFilteredTags[$i])」）。"
            }
        }
    }

    foreach ($beforeEntry in $BeforeSnapshot) {
        $afterEntry = $AfterSnapshot | Where-Object {
            ([string]$_.LanguageTag).Equals([string]$beforeEntry.LanguageTag, [StringComparison]::OrdinalIgnoreCase)
        } | Select-Object -First 1
        if ($null -eq $afterEntry) {
            return [pscustomobject]@{
                Ok     = $false
                Reason = "遺失原有語言「$($beforeEntry.LanguageTag)」。"
            }
        }

        $beforeKept = @($beforeEntry.Tips)
        $afterKept = @($afterEntry.Tips | Where-Object {
            -not ($AllowedAddedTip -and (Test-FastBopomofoTipEquals -Left $_ -Right $AllowedAddedTip))
        })

        if ($beforeKept.Count -ne $afterKept.Count) {
            return [pscustomobject]@{
                Ok     = $false
                Reason = "語言「$($beforeEntry.LanguageTag)」的其他輸入法數量改變（預期 $($beforeKept.Count) 項，回讀 $($afterKept.Count) 項）。"
            }
        }
        for ($j = 0; $j -lt $beforeKept.Count; $j++) {
            if (-not (Test-FastBopomofoTipEquals -Left $beforeKept[$j] -Right $afterKept[$j])) {
                return [pscustomobject]@{
                    Ok     = $false
                    Reason = "語言「$($beforeEntry.LanguageTag)」的其他輸入法或順序改變。"
                }
            }
        }
    }

    return [pscustomobject]@{ Ok = $true; Reason = "" }
}

function New-FastBopomofoInputMethodOps {
    param(
        [AllowNull()][scriptblock]$GetLanguageList = $null,
        [AllowNull()][scriptblock]$SetLanguageList = $null,
        [AllowNull()][scriptblock]$GetDefaultOverride = $null,
        [AllowNull()][scriptblock]$SetDefaultOverride = $null,
        [AllowNull()][scriptblock]$NewLanguageEntry = $null,
        [AllowNull()][scriptblock]$TestTipRegistered = $null
    )

    $defaultGetList = {
        $rawList = Get-WinUserLanguageList -ErrorAction Stop
        return ,$rawList
    }
    $defaultSetList = {
        param($LanguageList)
        Set-WinUserLanguageList -LanguageList $LanguageList -Force -ErrorAction Stop
    }
    $defaultGetOverride = {
        return (Get-WinDefaultInputMethodOverride -ErrorAction Stop)
    }
    $defaultSetOverride = {
        param([string]$InputTip)
        Set-WinDefaultInputMethodOverride -InputTip $InputTip -ErrorAction Stop
    }
    $defaultNewEntry = {
        param([string]$LanguageTag)
        $created = @(New-WinUserLanguageList -LanguageTag $LanguageTag -ErrorAction Stop)
        if ($created.Count -eq 0) {
            throw "Windows 未建立語言項目：$LanguageTag"
        }
        return $created[0]
    }
    $defaultTestRegistered = {
        param([string]$Tip)
        return (Test-FastBopomofoTipRegisteredInRegistry -Tip $Tip)
    }

    return @{
        GetLanguageList    = if ($null -ne $GetLanguageList)    { $GetLanguageList }    else { $defaultGetList }
        SetLanguageList    = if ($null -ne $SetLanguageList)    { $SetLanguageList }    else { $defaultSetList }
        GetDefaultOverride = if ($null -ne $GetDefaultOverride) { $GetDefaultOverride } else { $defaultGetOverride }
        SetDefaultOverride = if ($null -ne $SetDefaultOverride) { $SetDefaultOverride } else { $defaultSetOverride }
        NewLanguageEntry   = if ($null -ne $NewLanguageEntry)   { $NewLanguageEntry }   else { $defaultNewEntry }
        TestTipRegistered  = if ($null -ne $TestTipRegistered)  { $TestTipRegistered }  else { $defaultTestRegistered }
    }
}

function Get-FastBopomofoDefaultOverrideTip {
    param([AllowNull()]$OverrideResult)
    if ($null -eq $OverrideResult) { return "" }
    $tipProp = $OverrideResult.PSObject.Properties["InputMethodTip"]
    if ($null -eq $tipProp -or $null -eq $tipProp.Value) { return "" }
    return ([string]$tipProp.Value).Trim()
}

function Get-FastBopomofoInputMethodState {
    param([Parameter(Mandatory = $true)][hashtable]$Ops)

    $consts = Get-FastBopomofoInputMethodConstants
    $fastRegistered = $false
    try { $fastRegistered = [bool](& $Ops.TestTipRegistered $consts.FastTip) } catch { $fastRegistered = $false }

    $rawList = $null
    $overrideTip = ""
    try {
        $rawList = & $Ops.GetLanguageList
        $overrideObj = & $Ops.GetDefaultOverride
        $overrideTip = Get-FastBopomofoDefaultOverrideTip -OverrideResult $overrideObj
    }
    catch {
        return [pscustomobject]@{
            ReadOk                 = $false
            Error                  = $_.Exception.Message
            FastTip                = $consts.FastTip
            FastRegistered         = $fastRegistered
            FastPresent            = $false
            DefaultOverrideTip     = ""
            EffectiveDefaultTip    = ""
            DefaultIsExplicit      = $false
            IsFastDefault          = $false
            IsFastEffectiveDefault = $false
            DefaultSummary         = "無法讀取"
            Languages              = @()
        }
    }

    $snapshot = @(Copy-FastBopomofoLanguageSnapshot -LanguageList $rawList)
    $fastPresent = $false

    foreach ($entry in $snapshot) {
        foreach ($tipItem in $entry.Tips) {
            if (Test-FastBopomofoTipEquals -Left $tipItem -Right $consts.FastTip) {
                $fastPresent = $true
            }
        }
    }

    $defaultIsExplicit = -not [string]::IsNullOrWhiteSpace($overrideTip)
    $effectiveDefault = $overrideTip
    if (-not $defaultIsExplicit -and $snapshot.Count -gt 0 -and $snapshot[0].Tips.Count -gt 0) {
        $effectiveDefault = [string]$snapshot[0].Tips[0]
    }

    $isFastDefault = $defaultIsExplicit -and (Test-FastBopomofoTipEquals -Left $overrideTip -Right $consts.FastTip)
    $isFastEffectiveDefault = Test-FastBopomofoTipEquals -Left $effectiveDefault -Right $consts.FastTip

    $defaultSummary = if (-not $fastRegistered) {
        "尚未註冊"
    }
    elseif ($isFastDefault -and $fastPresent) {
        "已設為預設"
    }
    elseif ($isFastEffectiveDefault -and -not $defaultIsExplicit) {
        "預設未鎖定"
    }
    else {
        "其他輸入法"
    }

    return [pscustomobject]@{
        ReadOk                 = $true
        Error                  = ""
        FastTip                = $consts.FastTip
        FastRegistered         = $fastRegistered
        FastPresent            = $fastPresent
        DefaultOverrideTip     = $overrideTip
        EffectiveDefaultTip    = $effectiveDefault
        DefaultIsExplicit      = $defaultIsExplicit
        IsFastDefault          = $isFastDefault
        IsFastEffectiveDefault = $isFastEffectiveDefault
        DefaultSummary         = $defaultSummary
        Languages              = $snapshot
    }
}

function Set-FastBopomofoAsDefaultInputMethod {
    param([Parameter(Mandatory = $true)][hashtable]$Ops)

    $consts = Get-FastBopomofoInputMethodConstants
    $beforeState = Get-FastBopomofoInputMethodState -Ops $Ops
    if (-not $beforeState.ReadOk) {
        return [pscustomobject]@{
            Success    = $false
            StatusCode = "READ_FAILED"
            Message    = "無法讀取目前的 Windows 輸入法設定：$($beforeState.Error)。$($consts.ManualDefaultInstructions)"
            State      = $beforeState
        }
    }
    if (-not $beforeState.FastRegistered) {
        return [pscustomobject]@{
            Success    = $false
            StatusCode = "NOT_REGISTERED"
            Message    = "系統尚未註冊極速注音輸入法，請先重新執行安裝程式。$($consts.ManualDefaultInstructions)"
            State      = $beforeState
        }
    }
    if ($beforeState.IsFastDefault -and $beforeState.FastPresent) {
        return [pscustomobject]@{
            Success    = $true
            StatusCode = "ALREADY_DEFAULT"
            Message    = "極速注音目前已經是 Windows 預設輸入法。"
            State      = $beforeState
        }
    }

    $addedToList = $false
    $allowNewTag = ""
    try {
        if (-not $beforeState.FastPresent) {
            $languages = & $Ops.GetLanguageList
            $languageItems = ConvertTo-FastBopomofoItemArray -Value $languages
            $beforeSnap = @(Copy-FastBopomofoLanguageSnapshot -LanguageList $languages)
            $targetLang = $languageItems | Where-Object {
                ([string]$_.LanguageTag).Equals($consts.PreferredLocale, [StringComparison]::OrdinalIgnoreCase)
            } | Select-Object -First 1
            if ($null -eq $targetLang) {
                $targetLang = $languageItems | Where-Object {
                    ([string]$_.LanguageTag).Equals($consts.FallbackLocale, [StringComparison]::OrdinalIgnoreCase)
                } | Select-Object -First 1
            }
            if ($null -eq $targetLang) {
                $targetLang = & $Ops.NewLanguageEntry $consts.PreferredLocale
                $hasFastInNew = $false
                foreach ($newTip in (ConvertTo-FastBopomofoItemArray -Value $targetLang.InputMethodTips)) {
                    if (Test-FastBopomofoTipEquals -Left ([string]$newTip) -Right $consts.FastTip) {
                        $hasFastInNew = $true
                        break
                    }
                }
                if (-not $hasFastInNew) {
                    $targetLang.InputMethodTips.Add($consts.FastTip) | Out-Null
                }
                $languages.Add($targetLang) | Out-Null
                $allowNewTag = $consts.PreferredLocale
            }
            else {
                $targetLang.InputMethodTips.Add($consts.FastTip) | Out-Null
            }
            & $Ops.SetLanguageList $languages
            $addedToList = $true
        }
        else {
            $beforeSnap = $beforeState.Languages
        }

        & $Ops.SetDefaultOverride $consts.FastTip
    }
    catch {
        $afterErr = Get-FastBopomofoInputMethodState -Ops $Ops
        return [pscustomobject]@{
            Success    = $false
            StatusCode = "FAILED"
            Message    = "設定預設輸入法失敗：$($_.Exception.Message)。$($consts.ManualDefaultInstructions)"
            State      = $afterErr
        }
    }

    $afterState = Get-FastBopomofoInputMethodState -Ops $Ops
    if (-not $afterState.ReadOk) {
        return [pscustomobject]@{
            Success    = $false
            StatusCode = "VERIFY_FAILED"
            Message    = "已嘗試設定預設輸入法，但回讀驗證失敗：$($afterState.Error)。$($consts.ManualDefaultInstructions)"
            State      = $afterState
        }
    }
    if (-not $afterState.FastPresent) {
        return [pscustomobject]@{
            Success    = $false
            StatusCode = "VERIFY_FAILED"
            Message    = "操作後回讀驗證未通過：輸入法清單中找不到極速注音。$($consts.ManualDefaultInstructions)"
            State      = $afterState
        }
    }
    if (-not $afterState.IsFastDefault) {
        return [pscustomobject]@{
            Success    = $false
            StatusCode = "VERIFY_FAILED"
            Message    = "操作後回讀驗證未通過：Windows 預設輸入法覆寫仍不是極速注音。$($consts.ManualDefaultInstructions)"
            State      = $afterState
        }
    }

    if ($addedToList) {
        $preserved = Test-FastBopomofoPreservedLanguages `
            -BeforeSnapshot $beforeSnap `
            -AfterSnapshot $afterState.Languages `
            -AllowedAddedTip $consts.FastTip `
            -AllowNewLanguageTag $allowNewTag
    }
    else {
        $preserved = Test-FastBopomofoPreservedLanguages `
            -BeforeSnapshot $beforeSnap `
            -AfterSnapshot $afterState.Languages
    }
    if (-not $preserved.Ok) {
        return [pscustomobject]@{
            Success    = $false
            StatusCode = "VERIFY_FAILED"
            Message    = "操作後回讀驗證未通過：$($preserved.Reason)"
            State      = $afterState
        }
    }

    $doneMsg = if ($addedToList) {
        "已將極速注音加入輸入法清單並設為 Windows 預設，並已回讀驗證完成。"
    }
    else {
        "已將極速注音設為 Windows 預設輸入法，並已回讀驗證完成。"
    }
    return [pscustomobject]@{
        Success    = $true
        StatusCode = "APPLIED"
        Message    = $doneMsg
        State      = $afterState
    }
}
