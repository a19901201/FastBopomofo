# 按下控制台的每一個按鈕，任何一個丟出例外就失敗。
#
# 這支測試來自一次真實回報：什麼都沒輸入就按「列出這些字」，跳出
# 「不可在值為 Null 的運算式上呼叫方法」。原因是那個 TextBox 取名叫
# $input —— 那是 PowerShell 的自動變數（管線輸入列舉器），在事件處理程序
# 這種 scriptblock 裡會蓋掉同名的區域變數，於是 $input.Text 成了 null。
#
# 靜態檢查抓不到這種事，建構分頁也抓不到：控制項全部正常建立，錯誤只在
# 按下去的那一刻才發生。所以這裡真的去按。
#
# 安全性：$Context 指向暫存資料夾，PIMELauncher 路徑刻意指向不存在的檔案，
# 所以儲存只會寫到暫存區、重啟一律是無操作。不會碰到使用者的個人詞庫。
$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
$panelRoot = Join-Path $root "control_panel"
$moduleDirectory = Join-Path $panelRoot "modules"

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
. (Join-Path $panelRoot "restart_pime.ps1")
. (Join-Path $panelRoot "input_methods.ps1")

$failures = New-Object System.Collections.Generic.List[string]

# 按下去會跳對話框的按鈕會把測試整個卡住：MessageBox.Show 是同步的模態迴圈，
# PerformClick 要等它關掉才會回來，而測試環境裡沒有人去按確定。所以自備一個
# 看門狗，在模態迴圈跑起來的時候把對話框關掉，順便記下它的標題。
#
# 記標題不只是為了不卡住。使用者回報過「我啥都沒輸入按了一下就跳錯誤框」，
# 那正是這支測試要抓的東西——所以標題帶「失敗」或「錯誤」的一律算失敗。
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class DialogWatch {
    public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr p);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowTextW(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassNameW(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern IntPtr PostMessageW(IntPtr h, uint msg, IntPtr w, IntPtr l);

    public static string CloseFirstDialog() {
        string caption = null;
        EnumWindows(delegate(IntPtr hWnd, IntPtr lParam) {
            if (!IsWindowVisible(hWnd)) return true;
            StringBuilder cls = new StringBuilder(64);
            GetClassNameW(hWnd, cls, cls.Capacity);
            if (cls.ToString() != "#32770") return true;   // #32770 = 標準對話框類別
            StringBuilder text = new StringBuilder(512);
            GetWindowTextW(hWnd, text, text.Capacity);
            caption = text.ToString();
            PostMessageW(hWnd, 0x0010, IntPtr.Zero, IntPtr.Zero);   // WM_CLOSE
            return false;
        }, IntPtr.Zero);
        return caption;
    }
}
"@

# 每次按鈕都用它包起來：先武裝看門狗，按下去，再解除。
$script:dialogSeen = $null
$watchdog = New-Object System.Windows.Forms.Timer
$watchdog.Interval = 250
$watchdog.Add_Tick({
    $caption = [DialogWatch]::CloseFirstDialog()
    if ($caption) { $script:dialogSeen = $caption }
})

$sandbox = Join-Path ([IO.Path]::GetTempPath()) ("panel-buttons-" + [Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $sandbox -Force | Out-Null
try {
    $imeConsts = Get-FastBopomofoInputMethodConstants
    $otherTipA = "0404:{11111111-1111-1111-1111-111111111111}{22222222-2222-2222-2222-222222222222}"
    $otherTipB = "0404:{33333333-3333-3333-3333-333333333333}{44444444-4444-4444-4444-444444444444}"
    $mockImeState = @{
        Languages        = (New-Object "System.Collections.Generic.List[object]")
        DefaultOverride  = $otherTipA
        FastRegistered   = $true
        SetListCalls     = 0
        SetOverrideCalls = 0
        Notices          = (New-Object "System.Collections.Generic.List[string]")
        RealCmdletCalls  = (New-Object "System.Collections.Generic.List[string]")
    }
    $mockZhTips = New-Object "System.Collections.Generic.List[string]"
    $mockZhTips.Add($imeConsts.FastTip)
    $mockZhTips.Add($otherTipA)
    $mockZhTips.Add($otherTipB)
    $mockEnTips = New-Object "System.Collections.Generic.List[string]"
    $mockEnTips.Add("0409:00000409")
    $mockImeState.Languages.Add([pscustomobject]@{ LanguageTag = "zh-Hant-TW"; InputMethodTips = $mockZhTips })
    $mockImeState.Languages.Add([pscustomobject]@{ LanguageTag = "en-US"; InputMethodTips = $mockEnTips })

    $cloneMockImeLanguages = {
        param($sourceList)
        $copyList = New-Object "System.Collections.Generic.List[object]"
        if ($null -eq $sourceList) { return ,$copyList }
        foreach ($entry in $sourceList) {
            $tipsCopy = New-Object "System.Collections.Generic.List[string]"
            if ($null -ne $entry.InputMethodTips) {
                foreach ($tipVal in $entry.InputMethodTips) {
                    $tipsCopy.Add([string]$tipVal)
                }
            }
            $copyList.Add([pscustomobject]@{
                LanguageTag     = [string]$entry.LanguageTag
                InputMethodTips = $tipsCopy
            })
        }
        return ,$copyList
    }

    $fastTip = $imeConsts.FastTip
    $mockImeOps = New-FastBopomofoInputMethodOps `
        -GetLanguageList ({
            $copied = & $cloneMockImeLanguages $mockImeState.Languages
            return ,$copied
        }.GetNewClosure()) `
        -SetLanguageList ({
            param($LanguageList)
            $mockImeState.SetListCalls++
            $mockImeState.Languages = & $cloneMockImeLanguages $LanguageList
        }.GetNewClosure()) `
        -GetDefaultOverride ({
            if ([string]::IsNullOrEmpty($mockImeState.DefaultOverride)) { return $null }
            return [pscustomobject]@{ InputMethodTip = $mockImeState.DefaultOverride }
        }.GetNewClosure()) `
        -SetDefaultOverride ({
            param([string]$InputTip)
            $mockImeState.SetOverrideCalls++
            $mockImeState.DefaultOverride = $InputTip
        }.GetNewClosure()) `
        -NewLanguageEntry ({
            param([string]$LanguageTag)
            $newTips = New-Object "System.Collections.Generic.List[string]"
            $newTips.Add($otherTipA)
            return [pscustomobject]@{ LanguageTag = $LanguageTag; InputMethodTips = $newTips }
        }.GetNewClosure()) `
        -TestTipRegistered ({
            param([string]$Tip)
            if (-not [string]::IsNullOrWhiteSpace($Tip) -and
                $Tip.Trim().Equals($fastTip.Trim(), [StringComparison]::OrdinalIgnoreCase)) {
                return [bool]$mockImeState.FastRegistered
            }
            return $false
        }.GetNewClosure())

    $mockImeNotify = {
        param([string]$Message, [string]$Title, [string]$Level)
        $mockImeState.Notices.Add("$Title|$Level|$Message")
    }.GetNewClosure()

    $context = [pscustomobject]@{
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
        RestartPime  = ${function:Restart-Pime}
        CheckUpdate  = $null
        InputMethods = @{
            Ops        = $mockImeOps
            GetState   = ${function:Get-FastBopomofoInputMethodState}
            SetDefault = ${function:Set-FastBopomofoAsDefaultInputMethod}
            Notify     = $mockImeNotify
        }
        UiFont       = New-Object System.Drawing.Font("Microsoft JhengHei UI", 9)
        MonoFont     = New-Object System.Drawing.Font("Consolas", 9)
    }

    # 攔截真實 Windows 輸入法 Cmdlet：全按鈕測試期間絕不允許讀寫真實使用者清單。
    $script:blockedImeCmdletCalls = $mockImeState.RealCmdletCalls
    function global:Get-WinUserLanguageList {
        $script:blockedImeCmdletCalls.Add("Get-WinUserLanguageList")
        throw "測試隔離違規：不應呼叫真實 Get-WinUserLanguageList"
    }
    function global:Set-WinUserLanguageList {
        param($LanguageList, [switch]$Force)
        $script:blockedImeCmdletCalls.Add("Set-WinUserLanguageList")
        throw "測試隔離違規：不應呼叫真實 Set-WinUserLanguageList"
    }
    function global:Get-WinDefaultInputMethodOverride {
        $script:blockedImeCmdletCalls.Add("Get-WinDefaultInputMethodOverride")
        throw "測試隔離違規：不應呼叫真實 Get-WinDefaultInputMethodOverride"
    }
    function global:Set-WinDefaultInputMethodOverride {
        param([string]$InputTip)
        $script:blockedImeCmdletCalls.Add("Set-WinDefaultInputMethodOverride")
        throw "測試隔離違規：不應呼叫真實 Set-WinDefaultInputMethodOverride"
    }
    function global:New-WinUserLanguageList {
        param([string]$LanguageTag)
        $script:blockedImeCmdletCalls.Add("New-WinUserLanguageList")
        throw "測試隔離違規：不應呼叫真實 New-WinUserLanguageList"
    }

    function Get-Buttons {
        param($control)
        $found = @()
        foreach ($child in $control.Controls) {
            if ($child -is [System.Windows.Forms.Button]) { $found += $child }
            # TabControl 的 Controls 本身就是 TabPages。兩邊都走會讓分頁裡的
            # 每顆按鈕重複出現；個人詞庫那一頁因此被數了四遍，$clicked 的門檻
            # 看起來過得很輕鬆，其實一顆都沒真的按到。
            if ($child -isnot [System.Windows.Forms.TabControl] -and $child.Controls.Count -gt 0) {
                $found += Get-Buttons $child
            }
            # 分頁裡的分頁（個人詞庫有兩頁）也要走進去。
            if ($child -is [System.Windows.Forms.TabControl]) {
                foreach ($page in $child.TabPages) { $found += Get-Buttons $page }
            }
        }
        return $found
    }
    function Get-TextSnapshot {
        # 控制項裡所有看得到的字。用來判斷處理程序有沒有留下話。
        param($control)
        $parts = @()
        foreach ($child in $control.Controls) {
            if ($child -is [System.Windows.Forms.Label] -or
                $child -is [System.Windows.Forms.TextBox]) { $parts += [string]$child.Text }
            if ($child -isnot [System.Windows.Forms.TabControl] -and $child.Controls.Count -gt 0) {
                $parts += Get-TextSnapshot $child
            }
            if ($child -is [System.Windows.Forms.TabControl]) {
                foreach ($page in $child.TabPages) { $parts += Get-TextSnapshot $page }
            }
        }
        return ($parts -join "|")
    }

    # 直接觸發 Click，不走 PerformClick。
    #
    # PerformClick 會先問 CanSelect，而 CanSelect 沿著父鏈碰到沒有 Show 過的容器
    # 就是 false，於是它靜靜地什麼也不做。實測：41 顆按鈕裡有 26 顆——整個個人
    # 詞庫分頁——從來沒有被按過，而測試一路綠燈。20-lexicon.ps1 兩個真的壞掉的
    # 按鈕就是這樣活下來的。
    #
    # OnClick 是 protected，用反射叫它。這不是使用者的路徑，但這支測試要問的是
    # 「處理程序跑起來會不會炸」，不是「這顆按鈕在畫面上按不按得到」。
    $onClick = [System.Windows.Forms.Control].GetMethod(
        "OnClick",
        [System.Reflection.BindingFlags]::Instance -bor [System.Reflection.BindingFlags]::NonPublic)
    if (-not $onClick) {
        $failures.Add("找不到 Control.OnClick，這支測試沒有辦法觸發任何按鈕")
    }
    function Invoke-Click {
        param($Button)
        $onClick.Invoke($Button, @([EventArgs]::Empty))
    }

    # 先證明這個機制真的會叫到處理程序，而且是在容器裡的按鈕上——舊版的探針用
    # 一顆沒有父容器的孤兒按鈕，而孤兒按鈕的 CanSelect 剛好是 true，所以它證明
    # 不了巢狀按鈕按得到。
    $probeFired = $false
    $probePanel = New-Object System.Windows.Forms.Panel
    $probe = New-Object System.Windows.Forms.Button
    [void]$probePanel.Controls.Add($probe)
    $probe.Add_Click({ $script:probeFired = $true })
    Invoke-Click $probe
    if (-not $probeFired) {
        $failures.Add("觸發機制沒有叫到處理程序，這支測試等於空轉")
    }

    # 攔截 Start-Process，不要讓測試在使用者桌面上開視窗。
    #
    # 狀態頁的「開啟資料夾」會叫 explorer 開 $Context.StateRoot，而那是測試的
    # 暫存沙箱；測試結束刪掉沙箱之後，那個 Explorer 視窗就跳「位置無法使用」。
    # 這是把測試從空轉改成真的按之後才冒出來的副作用。
    #
    # 用同名的 global function 遮蔽 cmdlet，按鈕的程式碼路徑照樣走完，只是不會
    # 真的啟動任何東西——比整顆跳過更有價值：漏掉的話這顆鈕就完全沒被測到。
    $script:launched = New-Object System.Collections.Generic.List[string]
    function global:Start-Process {
        param(
            [string]$FilePath,
            $ArgumentList,
            [switch]$Wait,
            [switch]$PassThru,
            $Verb,
            $ErrorAction
        )
        $script:launched.Add("$FilePath $ArgumentList")
        return $null
    }

    $clicked = 0
    $importButtonSeen = 0
    $imeSetDefaultSeen = 0
    foreach ($file in Get-ChildItem -LiteralPath $moduleDirectory -Filter *.ps1 -File | Sort-Object Name) {
        $definition = & $file.FullName
        if ($definition -is [array]) { $definition = $definition[-1] }

        try {
            # 不掛 Form：見上面 probe 的說明。無父控制項時 Visible 預設為 true，
            # 按鈕才按得動。
            $control = & $definition.Build $context
            if (-not $control) { continue }

            foreach ($button in (Get-Buttons $control)) {
                $label = "$($definition.Name) / $($button.Text)"
                # PerformClick 不會把錯誤往外拋：PowerShell 的事件處理程序
                # 把例外寫進錯誤串流，WinForms 再自己彈出對話框。第一版用
                # try/catch 包起來，結果重現使用者的錯誤時仍然通過。改成比對
                # $Error 的變化。
                $before = $Error.Count
                $launchedBefore = $script:launched.Count
                $textBefore = Get-TextSnapshot $control
                # 空狀態下按。使用者第一次打開面板看到的就是這個狀態，
                # 而那正是回報發生的時機。
                $script:dialogSeen = $null
                $watchdog.Start()
                try { Invoke-Click $button } finally { $watchdog.Stop() }
                $clicked++
                # 事件處理程序裡的例外，$Error 抓不到（實測：非終止錯誤、明確
                # throw、非法路徑，三種都不會讓 $Error 增加）。所以真正在守的是
                # 「該做完的事有沒有做完」：開啟資料夾的終點是叫起 explorer。
                if ($button.Text -match "開啟" -and $button.Text -match "資料夾") {
                    if ($script:launched.Count -eq $launchedBefore -and
                            (Get-TextSnapshot $control) -eq $textBefore) {
                        # 既沒開資料夾也沒留下任何話，就是半路死了。沒設共用資料夾
                        # 時同步那顆會寫「還沒選共用資料夾」再返回，那是正常的。
                        $failures.Add("$label -> 既沒開啟資料夾也沒留下任何訊息，處理程序中途就死了")
                    }
                    elseif ($script:launched.Count -gt $launchedBefore) {
                        $opened = $script:launched[$script:launched.Count - 1]
                        if ($opened -match ("[" + [char]0 + "-" + [char]31 + "]")) {
                            $failures.Add("$label -> 開啟的路徑含控制字元，explorer 打不開：$opened")
                        }
                    }
                }
                if ($button.Text -eq "匯入微軟詞庫") {
                    $importButtonSeen++
                    if ($null -ne $script:dialogSeen) {
                        $failures.Add("$label -> 煙霧測試不應開啟對話框，但看到「$script:dialogSeen」")
                    }
                    if ((Get-TextSnapshot $control) -notmatch "找不到 PIME 的 Python") {
                        $failures.Add("$label -> 缺少 Python/工具時未顯示錯誤訊息")
                    }
                }
                if ($button.Text -eq "設為預設" -or $button.Text -eq "已是預設") {
                    $imeSetDefaultSeen++
                    if ($null -ne $script:dialogSeen) {
                        $failures.Add("$label -> 輸入法煙霧測試不應開啟對話框，但看到「$script:dialogSeen」")
                    }
                }
                if ($button.Text -match "微軟注音|新注音") {
                    $failures.Add("$label -> 控制台不應提供微軟注音控制按鈕")
                }
                if ($Error.Count -gt $before) {
                    $failures.Add("$label -> $($Error[0].Exception.Message)")
                }
                if ($script:dialogSeen -and $script:dialogSeen -match "失敗|錯誤") {
                    $failures.Add("$label -> 跳出錯誤對話框「$script:dialogSeen」")
                }
            }
        }
        catch {
            $failures.Add("$($file.Name) 建構失敗 -> $($_.Exception.Message)")
        }
        finally {
            if ($control) { $control.Dispose() }
        }
    }

    $watchdog.Dispose()
    Remove-Item -LiteralPath "function:global:Start-Process" -ErrorAction SilentlyContinue

    # 「開啟資料夾」有沒有真的試著開對地方。攔截之後仍然要驗它的意圖，
    # 否則遮蔽 cmdlet 就只是把那顆鈕變成永遠不會失敗的按鈕。
    $openedFolder = @($script:launched | Where-Object { $_ -match "explorer" })
    if ($openedFolder.Count -eq 0) {
        $failures.Add("沒有任何按鈕試著開啟資料夾，「開啟資料夾」可能沒被按到")
    }
    elseif (-not ($openedFolder | Where-Object { $_ -like "*$sandbox*" })) {
        # 只看第一個會誤判：個人詞庫的「開啟備份資料夾」修好之後也會叫起
        # explorer，而它開的是 %LOCALAPPDATA%，不是這個沙箱。要問的是「有沒有
        # 任何一顆開到設定資料夾」。
        $failures.Add("沒有任何按鈕開啟設定資料夾：$($openedFolder -join ' | ')")
    }

    if ($clicked -lt 8) {
        $failures.Add("只按到 $clicked 個按鈕，控制項走訪可能沒有深入分頁")
    }
    if ($importButtonSeen -lt 1) {
        $failures.Add("沒有找到「匯入微軟詞庫」按鈕")
    }
    if ($imeSetDefaultSeen -lt 1) {
        $failures.Add("狀態分頁缺少「設為預設」按鈕")
    }
    if ($mockImeState.DefaultOverride -ne $imeConsts.FastTip) {
        $failures.Add("按下「設為預設」後，mock 預設輸入法覆寫未更新為極速注音：$($mockImeState.DefaultOverride)")
    }
    $zhAfterMock = $mockImeState.Languages | Where-Object { $_.LanguageTag -eq "zh-Hant-TW" } | Select-Object -First 1
    $enAfterMock = $mockImeState.Languages | Where-Object { $_.LanguageTag -eq "en-US" } | Select-Object -First 1
    if (-not $zhAfterMock -or (($zhAfterMock.InputMethodTips -join "|") -ne "$($imeConsts.FastTip)|$otherTipA|$otherTipB")) {
        $failures.Add("設為預設後 mock 應保留所有既有中文鍵盤與順序")
    }
    if (-not $enAfterMock -or (($enAfterMock.InputMethodTips -join "|") -ne "0409:00000409")) {
        $failures.Add("設為預設後 mock 應保留其他語言與鍵盤")
    }
    if ($mockImeState.RealCmdletCalls.Count -gt 0) {
        $failures.Add("偵測到未隔離的真實輸入法 Cmdlet 呼叫：$($mockImeState.RealCmdletCalls -join ', ')")
    }

    $findAllControls = $null
    $findAllControls = {
        param($parent)
        $list = @()
        foreach ($child in $parent.Controls) {
            $list += $child
            if ($child.Controls.Count -gt 0) { $list += (& $findAllControls $child) }
        }
        return $list
    }

    # 狀態分頁要看得到語言模型與自動完成紀錄。上面的沙箱沒有 ModuleRoot，模型那
    # 一列根本不會出現，所以另外拿專案目錄當模組目錄建一次——它跟安裝後的模組目錄
    # 一樣有 bopomofo_core\data\bigram_model.*。
    $statusContext = $context.PSObject.Copy()
    $statusContext.ModuleRoot = $root
    Set-Content -LiteralPath (Join-Path $sandbox "completions.json") -Encoding Ascii -Value (
        '{"version": 1, "entries": {"ab": {"r": ["x", "y"], "n": 3, "last": 1}, "cd": {"r": ["x", "y"], "n": 1, "last": 1}, "ef": {"r": ["x", "y"], "n": 2, "last": 1}}}')
    $statusDefinition = & (Join-Path $moduleDirectory "10-status.ps1")
    $statusControl = & $statusDefinition.Build $statusContext
    try {
        $allStatusItems = & $findAllControls $statusControl
        $statusGrid = $allStatusItems | Where-Object { $_ -is [System.Windows.Forms.DataGridView] } | Select-Object -First 1
        if (-not $statusGrid) {
            $failures.Add("狀態分頁找不到診斷 DataGridView")
        }
        else {
            $statusRows = @(foreach ($row in $statusGrid.Rows) {
                [pscustomobject]@{ Item = [string]$row.Cells["item"].Value; State = [string]$row.Cells["state"].Value; Detail = [string]$row.Cells["detail"].Value }
            })
            $modelRow = $statusRows | Where-Object { $_.Item -like "雙詞語言模型*" } | Select-Object -First 1
            if (-not $modelRow -or $modelRow.State -ne "存在") {
                $failures.Add("狀態分頁沒有顯示語言模型存在：$($modelRow | Out-String)")
            }
            $completionRow = $statusRows | Where-Object { $_.Item -eq "自動完成紀錄" } | Select-Object -First 1
            if (-not $completionRow -or $completionRow.Detail -notlike "3 段*") {
                $failures.Add("狀態分頁沒有正確數出自動完成紀錄（應為 3 段；外層欄位剛好 2 個，別用 2 筆測）：$($completionRow | Out-String)")
            }
        }
        $diagToggleBtn = $allStatusItems | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Text -eq "展開細節" } | Select-Object -First 1
        if (-not $diagToggleBtn) {
            $failures.Add("狀態分頁找不到預設收合的「展開細節」按鈕")
        }
        else {
            Invoke-Click $diagToggleBtn
            if ($diagToggleBtn.Text -ne "收合細節") {
                $failures.Add("點擊「展開細節」後按鈕應變為「收合細節」，實際：$($diagToggleBtn.Text)")
            }
            Invoke-Click $diagToggleBtn
            if ($diagToggleBtn.Text -ne "展開細節") {
                $failures.Add("點擊「收合細節」後按鈕應變回「展開細節」，實際：$($diagToggleBtn.Text)")
            }
        }
    }
    finally {
        $statusControl.Dispose()
    }

    # 行程外候選視窗預設關閉：沒有偏好檔時按套用必須寫出 enabled=false 且無 BOM。
    $candidateUiFile = Join-Path $sandbox "candidate-ui.json"
    if (-not (Test-Path -LiteralPath $candidateUiFile)) {
        $failures.Add("按了套用，卻沒有寫出 candidate-ui.json")
    }
    else {
        $cBytes = [IO.File]::ReadAllBytes($candidateUiFile)
        if ($cBytes.Length -ge 3 -and $cBytes[0] -eq 0xEF -and $cBytes[1] -eq 0xBB -and $cBytes[2] -eq 0xBF) {
            $failures.Add("candidate-ui.json 帶了 BOM")
        }
        $cWritten = [Text.Encoding]::UTF8.GetString($cBytes) | ConvertFrom-Json
        if (-not ($cWritten.enabled -is [bool]) -or $cWritten.enabled -ne $false) {
            $failures.Add("沒有偏好檔時行程外候選窗應預設關閉並寫下 false，實際為：$($cWritten.enabled) ($($cWritten.enabled.GetType().Name))")
        }
    }

    # 行程外候選視窗：只接受明確布林 true 啟用（字串、整數、null、缺欄位、壞 JSON 一律關閉）。
    $candCases = @(
        @{ Label = "缺檔";       Raw = $null;                   Expect = $false },
        @{ Label = "字串 true";  Raw = '{"enabled":"true"}';    Expect = $false },
        @{ Label = "整數 1";     Raw = '{"enabled":1}';         Expect = $false },
        @{ Label = "null";       Raw = '{"enabled":null}';      Expect = $false },
        @{ Label = "缺欄位";     Raw = '{"version":1}';         Expect = $false },
        @{ Label = "壞 JSON";    Raw = '{not-json';             Expect = $false },
        @{ Label = "布林 false"; Raw = '{"enabled":false}';     Expect = $false },
        @{ Label = "布林 true";  Raw = '{"enabled":true}';      Expect = $true }
    )
    $candStatusDef = & (Join-Path $moduleDirectory "10-status.ps1")
    foreach ($case in $candCases) {
        if ($null -eq $case.Raw) {
            Remove-Item -LiteralPath $candidateUiFile -Force -ErrorAction SilentlyContinue
        }
        else {
            [IO.File]::WriteAllText($candidateUiFile, $case.Raw, (New-Object Text.UTF8Encoding($false)))
        }
        $candPanel = & $candStatusDef.Build $context
        try {
            $candAll = & $findAllControls $candPanel
            $candBox = $candAll | Where-Object { $_ -is [System.Windows.Forms.CheckBox] -and $_.Text -like "*行程外候選視窗*" } | Select-Object -First 1
            $candGrid = $candAll | Where-Object { $_ -is [System.Windows.Forms.DataGridView] } | Select-Object -First 1
            if (-not $candBox -or -not $candGrid) {
                $failures.Add("候選窗案例「$($case.Label)」找不到勾選框或診斷表格")
                continue
            }
            if ($candBox.Checked -ne $case.Expect) {
                $failures.Add("候選窗案例「$($case.Label)」預期 Checked=$($case.Expect)，實際=$($candBox.Checked)")
            }
            $expectStateText = if ($case.Expect) { "啟用" } else { "關閉" }
            $candRow = @(foreach ($row in $candGrid.Rows) {
                [pscustomobject]@{ Item = [string]$row.Cells["item"].Value; State = [string]$row.Cells["state"].Value }
            }) | Where-Object { $_.Item -eq "行程外候選視窗" } | Select-Object -First 1
            if (-not $candRow -or $candRow.State -ne $expectStateText) {
                $failures.Add("候選窗案例「$($case.Label)」診斷列預期「$expectStateText」，實際：$($candRow.State)")
            }
        }
        finally {
            $candPanel.Dispose()
        }
    }

    # 「套用並重啟 PIME」要真的把自動完成的開關寫下來。沒有偏好檔時勾選框顯示
    # 預設（開啟），按下套用就該寫出 enabled=true，而且不能帶 BOM。
    $autocompleteFile = Join-Path $sandbox "autocomplete.json"
    if (-not (Test-Path -LiteralPath $autocompleteFile)) {
        $failures.Add("按了套用，卻沒有寫出 autocomplete.json")
    }
    else {
        $bytes = [IO.File]::ReadAllBytes($autocompleteFile)
        if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
            $failures.Add("autocomplete.json 帶了 BOM")
        }
        $written = [Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json
        if ($written.enabled -ne $true) {
            $failures.Add("沒有偏好檔時自動完成應該顯示為開啟並照樣寫下，實際寫的是：$($written.enabled)")
        }
    }
    $updateCheckFile = Join-Path $sandbox "update-check.json"
    if (-not (Test-Path -LiteralPath $updateCheckFile)) {
        $failures.Add("按了套用，卻沒有寫出 update-check.json")
    }
    else {
        $uBytes = [IO.File]::ReadAllBytes($updateCheckFile)
        if ($uBytes.Length -ge 3 -and $uBytes[0] -eq 0xEF -and $uBytes[1] -eq 0xBB -and $uBytes[2] -eq 0xBF) {
            $failures.Add("update-check.json 帶了 BOM")
        }
        $uWritten = [Text.Encoding]::UTF8.GetString($uBytes) | ConvertFrom-Json
        if ($uWritten.enabled -ne $true) {
            $failures.Add("沒有偏好檔時自動檢查更新應該顯示為開啟並照樣寫下，實際寫的是：$($uWritten.enabled)")
        }
    }

    # 取消勾選「開機登入後及每天中午自動檢查更新」後按套用，必須寫出 enabled=false 且無 BOM。
    # 同時測試將行程外候選視窗從 true 切回 false。
    $toggleControl = & (Join-Path $moduleDirectory "10-status.ps1")
    $togglePanel = & $toggleControl.Build $context
    $toggleWatchdog = New-Object System.Windows.Forms.Timer
    $toggleWatchdog.Interval = 250
    $toggleWatchdog.Add_Tick({ [void][DialogWatch]::CloseFirstDialog() })
    try {
        $allStatusControls = & $findAllControls $togglePanel
        $updateBox = $allStatusControls | Where-Object { $_ -is [System.Windows.Forms.CheckBox] -and $_.Text -eq "開機登入後及每天中午自動檢查更新" } | Select-Object -First 1
        $candToggleBox = $allStatusControls | Where-Object { $_ -is [System.Windows.Forms.CheckBox] -and $_.Text -like "*行程外候選視窗*" } | Select-Object -First 1
        $applyBtn = $allStatusControls | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Text -eq "套用並重啟 PIME" } | Select-Object -First 1
        if (-not $updateBox -or -not $candToggleBox -or -not $applyBtn) {
            $failures.Add("找不到排程自動檢查更新勾選框、行程外候選窗勾選框或套用按鈕")
        }
        else {
            if (-not $updateBox.Checked) {
                $failures.Add("重新開啟狀態頁時，自動檢查更新勾選框應維持開啟")
            }
            if (-not $candToggleBox.Checked) {
                $failures.Add("前一個案例已寫入 true，重新開啟狀態頁時行程外候選窗應為開啟")
            }
            $updateBox.Checked = $false
            $candToggleBox.Checked = $false
            $toggleWatchdog.Start()
            try { Invoke-Click $applyBtn } finally { $toggleWatchdog.Stop() }
            $offBytes = [IO.File]::ReadAllBytes($updateCheckFile)
            if ($offBytes.Length -ge 3 -and $offBytes[0] -eq 0xEF -and $offBytes[1] -eq 0xBB -and $offBytes[2] -eq 0xBF) {
                $failures.Add("關閉更新檢查時寫出的 update-check.json 帶了 BOM")
            }
            $offWritten = [Text.Encoding]::UTF8.GetString($offBytes) | ConvertFrom-Json
            if ($offWritten.enabled -ne $false) {
                $failures.Add("取消勾選自動檢查更新並套用後應寫入 false，實際為：$($offWritten.enabled)")
            }
            $candOffBytes = [IO.File]::ReadAllBytes($candidateUiFile)
            if ($candOffBytes.Length -ge 3 -and $candOffBytes[0] -eq 0xEF -and $candOffBytes[1] -eq 0xBB -and $candOffBytes[2] -eq 0xBF) {
                $failures.Add("關閉行程外候選窗時寫出的 candidate-ui.json 帶了 BOM")
            }
            $candOffWritten = [Text.Encoding]::UTF8.GetString($candOffBytes) | ConvertFrom-Json
            if ($candOffWritten.enabled -ne $false) {
                $failures.Add("取消勾選行程外候選窗並套用後應寫入 false，實際為：$($candOffWritten.enabled)")
            }
        }
    }
    finally {
        $toggleWatchdog.Dispose()
        $togglePanel.Dispose()
    }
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
    Remove-Variable -Name "blockedImeCmdletCalls" -Scope Script -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $sandbox -Recurse -Force -ErrorAction SilentlyContinue
}

# --- 保留的自動變數不得拿來當區域變數名 -----------------------------------
#
# 按鈕測試抓不到這一類：$input 之所以爆炸，是因為訊息迴圈在跑時 PowerShell
# 把事件參數當成管線輸入傳進處理程序，自動變數才會蓋掉閉包捕捉到的同名變數。
# 從外面呼叫 PerformClick 重現不出來。這種事只能在寫下名字的當下擋掉。
$reserved = @(
    "input", "args", "error", "host", "home", "matches", "profile", "pwd",
    "this", "true", "false", "null", "PSItem", "PSCmdlet", "foreach", "switch",
    "StackTrace", "ExecutionContext", "MyInvocation", "PSBoundParameters"
)
foreach ($file in @(Get-ChildItem -LiteralPath $moduleDirectory -Filter *.ps1 -File) +
                  @(Get-Item (Join-Path $panelRoot "FastBopomofoControlPanel.ps1")) +
                  @(Get-Item (Join-Path $panelRoot "launch_fast_bopomofo.ps1")) +
                  @(Get-Item (Join-Path $panelRoot "restart_pime.ps1")) +
                  @(Get-Item (Join-Path $panelRoot "logging.ps1")) +
                  @(Get-Item (Join-Path $panelRoot "update_check.ps1")) +
                  @(Get-Item (Join-Path $panelRoot "input_methods.ps1"))) {
    $text = [IO.File]::ReadAllText($file.FullName)
    foreach ($name in $reserved) {
        if ($text -match ('\$' + $name + '\s*=')) {
            $failures.Add("$($file.Name) 把 `$$name 當成變數名，那是 PowerShell 的自動變數")
        }
    }
}

if ($failures.Count -gt 0) {
    foreach ($failure in $failures) { Write-Output "FAIL: $failure" }
    throw "control_panel_buttons_smoke 有 $($failures.Count) 項失敗。"
}
Write-Output "PASS: 控制台每顆按鈕的處理程序都跑得完，開啟資料夾的那幾顆確實開了"
