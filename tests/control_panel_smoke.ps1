# 控制台的守門測試。
#
# 三件事只會在成品上出錯，單元測試看不到：
#   1. 含中文的 .ps1 少了 UTF-8 BOM，Windows PowerShell 5.1 直接解析失敗
#   2. 按鍵對照表是 Python 字典的手抄副本，改了單邊就會與實際行為不符
#   3. 一個模組壞掉不該拖垮整個控制台 —— 那是模組化的全部意義
$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
$panelRoot = Join-Path $root "control_panel"
$shell = Join-Path $panelRoot "FastBopomofoControlPanel.ps1"
$launcher = Join-Path $panelRoot "launch_fast_bopomofo.ps1"
$moduleDirectory = Join-Path $panelRoot "modules"

$failures = New-Object System.Collections.Generic.List[string]
function Assert-True([bool]$condition, [string]$message) {
    if (-not $condition) { $failures.Add($message) }
}

# --- 1. 編碼與新入口 ------------------------------------------------------
Assert-True (Test-Path -LiteralPath $shell) "找不到控制台入口：$shell"
Assert-True (Test-Path -LiteralPath $launcher) "找不到桌面入口：$launcher"
$allPanelScripts = @(Get-ChildItem -LiteralPath $panelRoot -Filter *.ps1 -File -Recurse | ForEach-Object { $_.FullName })
foreach ($file in $allPanelScripts) {
    $bytes = [IO.File]::ReadAllBytes($file)
    $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    Assert-True $hasBom "缺少 UTF-8 BOM，Windows PowerShell 5.1 會解析錯誤：$file"
}

# --- 1b. GetNewClosure 閉包不得使用 $script: 或 $PSScriptRoot ------------
foreach ($file in $allPanelScripts) {
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($file, [ref]$tokens, [ref]$parseErrors)
    Assert-True ($parseErrors.Count -eq 0) "語法解析錯誤（$file）：$($parseErrors -join '; ')"
    $closures = $ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and
        $node.Member -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
        $node.Member.Value -eq "GetNewClosure" -and
        $node.Expression -is [System.Management.Automation.Language.ScriptBlockExpressionAst]
    }, $true)
    foreach ($call in $closures) {
        $block = $call.Expression.ScriptBlock
        $badVars = $block.FindAll({
            param($node)
            if ($node -isnot [System.Management.Automation.Language.VariableExpressionAst]) { return $false }
            $vp = $node.VariablePath
            return ($vp.IsScript -or $vp.UserPath -eq "PSScriptRoot")
        }, $true)
        foreach ($badVar in $badVars) {
            Assert-True $false ("$file 第 $($badVar.Extent.StartLineNumber) 行的 GetNewClosure 閉包使用了 `$$($badVar.VariablePath.UserPath)，閉包作用域抓不到外層 script 變數或 PSScriptRoot")
        }
    }
}

# --- 1c. REBUILD.md 契約：路徑、單實例、候選窗輔助程式、排程更新與側欄 ------
$shellText = [IO.File]::ReadAllText($shell, [Text.UTF8Encoding]::new($false))
Assert-True ($shellText -match [regex]::Escape('Join-Path $env:APPDATA "FastBopomofo"')) "控制台沒有使用 %APPDATA%\FastBopomofo"
Assert-True ($shellText -match [regex]::Escape('Local\FastBopomofo.ControlPanel')) "控制台缺少獨立單實例互斥鎖 Local\FastBopomofo.ControlPanel"
Assert-True ($shellText -match [regex]::Escape('Local\FastBopomofo.ControlPanel.Wake')) "控制台缺少單實例喚起事件 Local\FastBopomofo.ControlPanel.Wake"
Assert-True ($shellText -match [regex]::Escape('$panelState.AllowExit')) "控制台退出旗標沒有放在共用狀態 hashtable 中"
Assert-True ($shellText -notmatch '\.Add_Shown\(') "更新已改由 Windows 工作排程處理，控制台不應在 Add_Shown 自動連網檢查更新"
Assert-True ($shellText -notmatch 'UpdateRunspace|UpdateAsync|\$updateTimer') "控制台仍殘留舊版背景自動更新 runspace/timer"
Assert-True ($shellText -match [regex]::Escape('Invoke-FastBopomofoUpdateCheck')) "控制台應保留手動檢查更新元件引用"
Assert-True ($shellText -match [regex]::Escape('KeyPreview = $true')) "控制台應啟用 KeyPreview 以支援全域鍵盤切換"
Assert-True ($shellText -match [regex]::Escape('AutoScaleMode]::Dpi')) "控制台應啟用 DPI 自動縮放"
Assert-True ($shellText -notmatch 'PinnedBopomofo|SmartPriority') "控制台入口仍殘留舊識別碼"

# --- 1c-2. 側欄常駐外部連結與實際開啟路徑（不開瀏覽器） ------------------
$expectedRepoUrl = "https://github.com/a19901201/FastBopomofo"
$expectedIssueUrl = "https://github.com/a19901201/FastBopomofo/issues/new"
Assert-True ($shellText -match [regex]::Escape($expectedRepoUrl)) "控制台缺少開源庫網址：$expectedRepoUrl"
Assert-True ($shellText -match [regex]::Escape($expectedIssueUrl)) "控制台缺少回報問題議題網址：$expectedIssueUrl"
Assert-True ($shellText -match [regex]::Escape('"開源專案"')) "控制台側欄缺少「開源專案」連結"
Assert-True ($shellText -match [regex]::Escape('"回報問題"')) "控制台側欄缺少「回報問題」連結"
Assert-True ($shellText -match [regex]::Escape('SetToolTip($repoLink')) "開源專案連結應設定 tooltip"
Assert-True ($shellText -match [regex]::Escape('SetToolTip($issueLink')) "回報問題連結應設定 tooltip"
Assert-True ($shellText -match [regex]::Escape('Keys]::Space')) "側欄外部連結應支援 Space 鍵盤操作"

$shellTokens = $null
$shellParseErrors = $null
$shellAst = [System.Management.Automation.Language.Parser]::ParseFile($shell, [ref]$shellTokens, [ref]$shellParseErrors)
$openLinkAssign = $shellAst.Find({
    param($node)
    $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and
    $node.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
    $node.Left.VariablePath.UserPath -eq "openExternalLink"
}, $true)
Assert-True ($null -ne $openLinkAssign) "在控制台 AST 中找不到 `$openExternalLink 處理程序"

if ($openLinkAssign) {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class SmokeDialogWatch {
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
            if (cls.ToString() != "#32770") return true;
            StringBuilder text = new StringBuilder(512);
            GetWindowTextW(hWnd, text, text.Capacity);
            caption = text.ToString();
            PostMessageW(hWnd, 0x0010, IntPtr.Zero, IntPtr.Zero);
            return false;
        }, IntPtr.Zero);
        return caption;
    }
}
"@
    $invokeExpr = $openLinkAssign.Right.Expression
    $linkScript = if ($invokeExpr -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and
                      $invokeExpr.Expression -is [System.Management.Automation.Language.ScriptBlockExpressionAst]) {
        [scriptblock]::Create($invokeExpr.Expression.ScriptBlock.Extent.Text.Trim('{', '}'))
    } else { $null }
    Assert-True ($null -ne $linkScript) "無法解析 `$openExternalLink 實際腳本區塊"

    if ($linkScript) {
        $script:smokeUrls = New-Object System.Collections.Generic.List[string]
        $script:smokeThrowStart = $false
        $script:smokeLogs = New-Object System.Collections.Generic.List[string]
        $script:smokeDialogCaption = $null
        $smokeWatchdog = New-Object System.Windows.Forms.Timer
        $smokeWatchdog.Interval = 150
        $smokeWatchdog.Add_Tick({
            $cap = [SmokeDialogWatch]::CloseFirstDialog()
            if ($cap) { $script:smokeDialogCaption = $cap }
        })
        $context = [pscustomobject]@{ StateRoot = $env:TEMP }
        $panelState = @{
            WriteLog = {
                param($Component, $Level, $Message, $StateRoot)
                $script:smokeLogs.Add("$Level|$Message")
            }
        }
        function global:Start-Process {
            param([string]$FilePath, $ArgumentList, [switch]$Wait, [switch]$PassThru, $Verb, $ErrorAction)
            if ($script:smokeThrowStart) { throw "模擬開啟瀏覽器失敗" }
            $script:smokeUrls.Add($FilePath)
            return $null
        }
        try {
            $okRepo = & $linkScript $expectedRepoUrl "開源專案"
            $okIssue = & $linkScript $expectedIssueUrl "回報問題"
            Assert-True ($okRepo -eq $true) "開源專案連結處理程序應回傳 true"
            Assert-True ($okIssue -eq $true) "回報問題連結處理程序應回傳 true"
            Assert-True ($script:smokeUrls.Count -eq 2 -and $script:smokeUrls[0] -eq $expectedRepoUrl -and $script:smokeUrls[1] -eq $expectedIssueUrl) `
                "實際送交 Start-Process 的連結不符：$($script:smokeUrls -join ', ')"

            # 無效協定的連結應被拒絕並顯示錯誤回饋，不呼叫 Start-Process
            $script:smokeDialogCaption = $null
            $smokeWatchdog.Start()
            try { $okBad = & $linkScript "http://example.com" "測試連結" } finally { $smokeWatchdog.Stop() }
            Assert-True ($okBad -eq $false) "非 https 連結應被拒絕並回傳 false"
            Assert-True ($script:smokeUrls.Count -eq 2) "非 https 連結不應呼叫 Start-Process"
            Assert-True ($script:smokeDialogCaption -eq "無法開啟連結") "非 https 連結應彈出無法開啟連結回饋，實際：$script:smokeDialogCaption"

            # 開啟失敗時應記錄警告並顯示錯誤回饋
            $script:smokeThrowStart = $true
            $script:smokeDialogCaption = $null
            $smokeWatchdog.Start()
            try { $okErr = & $linkScript $expectedRepoUrl "開源專案" } finally { $smokeWatchdog.Stop() }
            Assert-True ($okErr -eq $false) "開啟失敗時應回傳 false"
            Assert-True ($script:smokeDialogCaption -eq "無法開啟連結") "開啟失敗時應彈出無法開啟連結回饋，實際：$script:smokeDialogCaption"
            Assert-True (@($script:smokeLogs | Where-Object { $_ -like "WARN|開啟外部連結失敗*" }).Count -ge 1) "開啟失敗時應寫入 WARN 日誌"
        }
        finally {
            $smokeWatchdog.Dispose()
            Remove-Item -LiteralPath "function:global:Start-Process" -ErrorAction SilentlyContinue
        }
    }
}

$launcherText = [IO.File]::ReadAllText($launcher, [Text.UTF8Encoding]::new($false))
Assert-True ($launcherText -match [regex]::Escape('FastBopomofoControlPanel.ps1')) "桌面入口沒有指向 FastBopomofoControlPanel.ps1"
Assert-True ($launcherText -match [regex]::Escape('FastBopomofoCandidateUI.exe')) "桌面入口沒有指向 FastBopomofoCandidateUI.exe"
Assert-True ($launcherText -match [regex]::Escape('Get-ProcessesMatchingPath')) "桌面入口關閉輔助程式時沒有比對執行檔路徑"
Assert-True ($launcherText -notmatch 'PinnedBopomofo|SmartPriority') "桌面入口仍殘留舊識別碼"

# --- 1d. 更新檢查偏好：預設開啟、可關閉 -----------------------------------
. (Join-Path $panelRoot "update_check.ps1")
$updTemp = Join-Path ([IO.Path]::GetTempPath()) ("update-check-" + [Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $updTemp -Force | Out-Null
try {
    $updPref = Join-Path $updTemp "update-check.json"
    Assert-True (Get-FastBopomofoUpdateCheckEnabled -Path $updPref) "偏好檔不存在時，更新檢查應預設開啟"
    Set-FastBopomofoUpdateCheckEnabled -Path $updPref -Enabled $false
    Assert-True (-not (Get-FastBopomofoUpdateCheckEnabled -Path $updPref)) "設定為 false 後，更新檢查應關閉"
    $updBytes = [IO.File]::ReadAllBytes($updPref)
    $updHasBom = $updBytes.Length -ge 3 -and $updBytes[0] -eq 0xEF -and $updBytes[1] -eq 0xBB -and $updBytes[2] -eq 0xBF
    Assert-True (-not $updHasBom) "update-check.json 不應帶 UTF-8 BOM"
    Set-FastBopomofoUpdateCheckEnabled -Path $updPref -Enabled $true
    Assert-True (Get-FastBopomofoUpdateCheckEnabled -Path $updPref) "設定回 true 後，更新檢查應開啟"
}
finally {
    Remove-Item -LiteralPath $updTemp -Recurse -Force -ErrorAction SilentlyContinue
}

# --- 2. 模組合約 ---------------------------------------------------------
$modules = @()
foreach ($file in Get-ChildItem -LiteralPath $moduleDirectory -Filter *.ps1 -File | Sort-Object Name) {
    $definition = & $file.FullName
    if ($definition -is [array]) { $definition = $definition[-1] }
    Assert-True ($null -ne $definition) "模組沒有輸出定義：$($file.Name)"
    Assert-True ([bool]$definition.Name) "模組缺少 Name：$($file.Name)"
    Assert-True ($definition.Build -is [scriptblock]) "模組的 Build 不是 scriptblock：$($file.Name)"
    Assert-True ($null -ne $definition.Order) "模組缺少 Order：$($file.Name)"
    $modules += [pscustomobject]@{ File = $file.Name; Definition = $definition }
}
Assert-True ($modules.Count -ge 4) "預期至少四個模組，實際 $($modules.Count) 個"

# --- 3. 按鍵表與 Python 原始碼一致 --------------------------------------
# 用 ast 解析而非 import：pime_module 需要 PIME 的執行環境才載入得起來。
$python = Get-Command python -ErrorAction SilentlyContinue
if (-not $python) {
    Write-Output "略過按鍵表比對：找不到 python"
}
else {
    $extractor = Join-Path $env:TEMP "control_panel_keymap_dump.py"
    @'
import ast, json, os, sys
root = sys.argv[1]
sys.path.insert(0, root)
from bopomofo_core.keymap import KEY_TO_SYMBOL

ime_path = os.path.join(root, "pime_module", "fast_bopomofo_ime.py")
if not os.path.exists(ime_path):
    ime_path = os.path.join(root, "pime_module", "pinned_bopomofo_ime.py")
source = open(ime_path, encoding="utf-8").read()
tree = ast.parse(source)
constants, ctrl = {}, {}
for node in tree.body:
    if not isinstance(node, ast.Assign):
        continue
    name = node.targets[0].id if isinstance(node.targets[0], ast.Name) else None
    if name and name.startswith("VK_") and isinstance(node.value, ast.Constant):
        constants[name] = node.value.value
    if name == "CTRL_PUNCTUATION":
        for key, value in zip(node.value.keys, node.value.values):
            code, shift = key.elts
            code = constants[code.id] if isinstance(code, ast.Name) else code.value
            ctrl["%d|%s" % (code, shift.value)] = value.value
# 寫檔而不是 print。注音符號經過 stdout 時要看主控台的字碼頁臉色：GitHub
# runner 上 Python 的 stdout 是 cp1252，遇到 ㄅ（U+3105）直接 UnicodeEncodeError，
# 輸出變成空的，比對就報「UI 41 筆、Python 0 筆」。本機主控台是中文環境所以
# 一路都過，只有 CI 會紅——這種只在別的機器上失敗的測試最難查。
# 指定 encoding 寫檔，結果就跟執行環境無關。
out = sys.argv[2]
with open(out, "w", encoding="utf-8") as handle:
    json.dump({"bopomofo": KEY_TO_SYMBOL, "ctrl": ctrl}, handle, ensure_ascii=False)
'@ | Set-Content -LiteralPath $extractor -Encoding UTF8

    $dumpPath = Join-Path $env:TEMP "control_panel_keymap_dump.json"
    & $python.Source $extractor $root $dumpPath | Out-Null
    if (-not (Test-Path -LiteralPath $dumpPath)) {
        throw "按鍵表匯出失敗：$extractor 沒有產生 $dumpPath"
    }
    $dump = [IO.File]::ReadAllText($dumpPath, [Text.UTF8Encoding]::new($false)) | ConvertFrom-Json
    Remove-Item -LiteralPath $extractor -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $dumpPath -Force -ErrorAction SilentlyContinue

    # 虛擬鍵碼 → 鍵面字元，與對照表模組畫在鍵盤上的位置對應。
    $vkToKey = @{
        "0x31" = "1"; "0xBA" = ";"; "0xBC" = ","; "0xBE" = "."
        "0xBF" = "/"; "0xDB" = "["; "0xDD" = "]"; "0xDE" = "'"
    }

    $keymapModule = ($modules | Where-Object { $_.File -like "*guide*" }).Definition
    Assert-True ($null -ne $keymapModule.Tables) "按鍵對照模組沒有輸出 Tables，無法比對"

    if ($keymapModule.Tables) {
        # 3a. 注音表：Python 的空白鍵（一聲）在 UI 上單獨呈現，不在鍵位表內。
        $expected = @{}
        foreach ($property in $dump.bopomofo.PSObject.Properties) {
            if ($property.Name -eq " ") { continue }
            $expected[$property.Name] = $property.Value
        }
        $actual = $keymapModule.Tables.Bopomofo
        Assert-True ($actual.Count -eq $expected.Count) `
            "注音表筆數不符：UI $($actual.Count) 筆，Python $($expected.Count) 筆"
        foreach ($key in $expected.Keys) {
            Assert-True ($actual[$key] -eq $expected[$key]) `
                "注音表不符：'$key' UI 是 '$($actual[$key])'，Python 是 '$($expected[$key])'"
        }

        # 3b. Ctrl 標點表，含 Shift 變體。
        $expectedCtrl = @{}
        $expectedCtrlShift = @{}
        foreach ($property in $dump.ctrl.PSObject.Properties) {
            $parts = $property.Name -split "\|"
            $keyChar = $vkToKey[("0x{0:X2}" -f [int]$parts[0])]
            Assert-True ([bool]$keyChar) "測試沒有涵蓋虛擬鍵碼 $($parts[0])，請補進 vkToKey"
            if ($parts[1] -eq "True") { $expectedCtrlShift[$keyChar] = $property.Value }
            else { $expectedCtrl[$keyChar] = $property.Value }
        }
        foreach ($pair in @(
            @{ Label = "Ctrl";       Expected = $expectedCtrl;      Actual = $keymapModule.Tables.Ctrl },
            @{ Label = "Ctrl+Shift"; Expected = $expectedCtrlShift; Actual = $keymapModule.Tables.CtrlShift })) {
            Assert-True ($pair.Actual.Count -eq $pair.Expected.Count) `
                "$($pair.Label) 標點表筆數不符：UI $($pair.Actual.Count) 筆，Python $($pair.Expected.Count) 筆"
            foreach ($key in $pair.Expected.Keys) {
                Assert-True ($pair.Actual[$key] -eq $pair.Expected[$key]) `
                    "$($pair.Label) 標點不符：'$key' UI 是 '$($pair.Actual[$key])'，Python 是 '$($pair.Expected[$key])'"
            }
        }
    }
}

# --- 3c. 說明內容真的產生得出來 -------------------------------------------
# 只檢查「建構成功」不夠：整份說明是靠一連串閉包附加文字，閉包抓不到東西時
# 會安靜地產出一個空白頁，分頁看起來完全正常。所以直接讀回文字長度與關鍵字。
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$fixtureContext = [pscustomobject]@{
    UiFont   = New-Object System.Drawing.Font("Microsoft JhengHei UI", 9)
    MonoFont = New-Object System.Drawing.Font("Consolas", 9)
}
$guideDefinition = ($modules | Where-Object { $_.File -like "*guide*" }).Definition
$guide = & $guideDefinition.Build $fixtureContext
Assert-True ($guide -is [System.Windows.Forms.RichTextBox]) "使用說明沒有回傳文字控制項"
if ($guide -is [System.Windows.Forms.RichTextBox]) {
    Assert-True ($guide.TextLength -gt 600) "使用說明內容過短（$($guide.TextLength) 字），閉包可能沒抓到東西"
    foreach ($topic in @("空白鍵", "Shift", "Ctrl", "個人詞庫", "候選字過濾", "FastBopomofo")) {
        Assert-True ($guide.Text -match [regex]::Escape($topic)) "使用說明沒有提到「$topic」"
    }
    # 標點對照表必須是從 Tables 產生的，不是另外手寫一份。
    foreach ($key in $guideDefinition.Tables.Ctrl.Keys) {
        $mark = $guideDefinition.Tables.Ctrl[$key]
        Assert-True ($guide.Text -match [regex]::Escape($mark)) "說明裡找不到標點「$mark」"
    }
}
$guide.Dispose()

# --- 4. 壞掉的模組不會拖垮控制台 ----------------------------------------
# 真的放一個壞檔進去再跑整個殼，而不是只檢查程式碼裡有 try/catch。
$broken = Join-Path $moduleDirectory "99-broken-smoke-fixture.ps1"
# 數量從實際的模組檔數推導，不要寫死。寫死的那一版在新增分頁時會失敗，而它
# 抱怨的是「壞掉的模組拖垮了控制台」——跟真正的原因毫無關係，訊息本身也早就
# 跟數字對不上了（寫著「三個模組」卻在檢查 4）。
$moduleCount = @(Get-ChildItem -LiteralPath $moduleDirectory -Filter "*.ps1" -File).Count
try {
    Set-Content -LiteralPath $broken -Encoding UTF8 -Value 'throw "測試用的故意失敗"'
    $output = & $shell -NoShow 2>&1 | Out-String
    Assert-True ($output -match "modules=$($moduleCount + 1)") `
        "壞掉的模組應仍被列出並以錯誤分頁呈現，實際輸出：$output"
    Assert-True ($output -match "buildFailures=0") "只有載入失敗的模組不該再產生建構失敗：$output"
    Assert-True ($output -match "載入失敗") "壞掉的模組沒有被標示為載入失敗：$output"
    foreach ($name in @("狀態", "個人詞庫", "使用說明", "候選字過濾", "同步")) {
        Assert-True ($output -match $name) "壞掉的模組拖垮了「$name」分頁：$output"
    }
}
finally {
    Remove-Item -LiteralPath $broken -Force -ErrorAction SilentlyContinue
}

# --- 5. 正常情況 ---------------------------------------------------------
$output = & $shell -NoShow 2>&1 | Out-String
Assert-True ($output -match "modules=$moduleCount") "預期載入 $moduleCount 個模組：$output"
Assert-True ($output -notmatch "載入失敗") "正常情況不該有模組載入失敗：$output"
# 建構失敗的分頁標題是正常的，只有內容變成錯誤訊息，所以必須另外檢查 ——
# 少了這一項，20-lexicon 在閉包裡呼叫不到輔助函式的 bug 就矇混過關了。
Assert-True ($output -match "buildFailures=0") "有模組建構失敗：$output"

# --- 6. 多尺寸、展開收合、最大化還原與模擬 DPI 縮放排版驗證 ----------------
$layoutSandbox = Join-Path ([IO.Path]::GetTempPath()) ("fastbopomofo-layout-smoke-" + [Guid]::NewGuid().ToString("N"))
$layoutWrapper = Join-Path $panelRoot ("_layout_smoke_" + [Guid]::NewGuid().ToString("N") + ".ps1")
$oldAppDataLayout = $env:APPDATA
$oldLocalAppDataLayout = $env:LOCALAPPDATA
try {
    New-Item -ItemType Directory -Path $layoutSandbox -Force | Out-Null
    $env:APPDATA = $layoutSandbox
    $env:LOCALAPPDATA = $layoutSandbox

    $shellSource = [IO.File]::ReadAllText($shell, [Text.UTF8Encoding]::new($false))
    $noShowMarker = "if (`$NoShow) {"
    $noShowIdx = $shellSource.LastIndexOf($noShowMarker)
    Assert-True ($noShowIdx -gt 0) "找不到 FastBopomofoControlPanel.ps1 的 -NoShow 區塊，無法執行排版驗證"
    if ($noShowIdx -gt 0) {
        [IO.File]::WriteAllText($layoutWrapper, $shellSource.Substring(0, $noShowIdx) + "`r`nreturn `$form", [Text.UTF8Encoding]::new($true))
        # 傳入 -NoShow 以跳過單實例互斥鎖、喚起事件與啟動備份，確保排版測試完全隔離。
        $layoutForm = & $layoutWrapper -NoShow
        try {
            $layoutForm.Opacity = 0
            $layoutForm.ShowInTaskbar = $false
            $layoutForm.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
            $layoutForm.Location = New-Object System.Drawing.Point(-3000, -3000)
            $layoutForm.Show()
            [System.Windows.Forms.Application]::DoEvents()

            $shellLayout = $layoutForm.Controls[0]
            $sidebar = $shellLayout.Controls[0]
            $mainArea = $shellLayout.Controls[1]
            $headerPanel = $mainArea.Controls[0]
            $contentHost = $mainArea.Controls[1]
            $brandPanel = $sidebar.Controls[0]
            $brandBadge = $brandPanel.Controls[0]
            $navScroll = $sidebar.Controls[2]
            $navList = $navScroll.Controls[0]
            $sidebarFooter = $sidebar.Controls[3]
            $linksRow = $sidebarFooter.Controls[1]

            $statusPage = ($contentHost.Controls | Where-Object { $_.Visible } | Select-Object -First 1).Controls[0]
            $scrollHost = $statusPage.Controls[0]
            $actionBar = $statusPage.Controls[1]
            $contentStack = $scrollHost.Controls[0]
            $summaryCard = $contentStack.Controls[0]
            $imeCard = $contentStack.Controls[2]
            $diagCard = $contentStack.Controls[3]
            $diagHeader = $diagCard.Controls[0]
            $diagBody = $diagCard.Controls[1]
            $diagBtn = $diagHeader.Controls[2]
            $buttons = $actionBar.Controls[0]
            $onClickMethod = [System.Windows.Forms.Control].GetMethod(
                "OnClick",
                [System.Reflection.BindingFlags]::Instance -bor [System.Reflection.BindingFlags]::NonPublic
            )

            $assertLayoutState = {
                param([string]$Tag)
                [System.Windows.Forms.Application]::DoEvents()

                Assert-True ($sidebarFooter.Bottom -le ($sidebar.Height + 1)) `
                    "[$Tag] 側欄底部超出側欄高度：$($sidebarFooter.Bottom) > $($sidebar.Height)"
                foreach ($fc in $sidebarFooter.Controls) {
                    Assert-True ($fc.Right -le ($sidebarFooter.ClientSize.Width + 1)) `
                        "[$Tag] 側欄頁尾子控制項 $($fc.GetType().Name) 超出右邊界：$($fc.Right) > $($sidebarFooter.ClientSize.Width)"
                }
                foreach ($lk in $linksRow.Controls) {
                    Assert-True ($lk.Right -le ($linksRow.ClientSize.Width + 1) -and $lk.Bottom -le ($linksRow.ClientSize.Height + 1)) `
                        "[$Tag] 側欄連結「$($lk.Text)」被裁切"
                }
                Assert-True (-not $navScroll.HorizontalScroll.Visible) "[$Tag] 側欄導覽不應出現水平捲軸"
                foreach ($nr in $navList.Controls) {
                    $nb = $nr.Controls[1]
                    $needNavW = [System.Windows.Forms.TextRenderer]::MeasureText($nb.Text, $nb.Font).Width + $nb.Padding.Horizontal
                    Assert-True ($needNavW -le ($nb.Width + 2)) "[$Tag] 側欄標籤「$($nb.Text)」文字過窄可能被裁切"
                }
                Assert-True ([Math]::Abs($brandBadge.Width - $brandBadge.Height) -le 1) `
                    "[$Tag] 品牌徽章應保持正方形：$($brandBadge.Width)x$($brandBadge.Height)"

                $hdrStack = $headerPanel.Controls[0]
                $hdrBadge = $headerPanel.Controls[1]
                Assert-True ($hdrBadge.Right -le ($headerPanel.ClientSize.Width + 1)) `
                    "[$Tag] 標題列頁碼徽章超出右邊界"
                Assert-True ($hdrStack.Right -le ($hdrBadge.Left + 1)) `
                    "[$Tag] 標題列文字與頁碼徽章重疊"

                Assert-True (-not $scrollHost.HorizontalScroll.Visible) `
                    "[$Tag] 狀態頁出現水平捲軸（stackW=$($contentStack.Width), scrollClientW=$($scrollHost.ClientSize.Width)）"
                $minStackFill = $scrollHost.ClientSize.Width - $scrollHost.Padding.Horizontal - 20
                Assert-True ($contentStack.Width -ge $minStackFill) `
                    "[$Tag] 狀態頁卡片未填滿可用寬度（stackW=$($contentStack.Width), scrollClientW=$($scrollHost.ClientSize.Width)）"
                for ($ci = 0; $ci -lt $contentStack.Controls.Count; $ci++) {
                    $cardCtrl = $contentStack.Controls[$ci]
                    Assert-True ($cardCtrl.Right -le ($scrollHost.ClientSize.Width + 1)) `
                        "[$Tag] 卡片 $ci 超出 scrollHost 可視寬度"
                }
                foreach ($cell in $summaryCard.Controls) {
                    Assert-True ($cell.Right -le ($summaryCard.ClientSize.Width + 1) -and $cell.Bottom -le ($summaryCard.ClientSize.Height + 1)) `
                        "[$Tag] 摘要卡儲存格超出邊界"
                    foreach ($lbl in $cell.Controls) {
                        $mw = [System.Windows.Forms.TextRenderer]::MeasureText($lbl.Text, $lbl.Font).Width
                        Assert-True ($mw -le ($cell.ClientSize.Width + 2)) `
                            "[$Tag] 摘要卡文字「$($lbl.Text)」被裁切"
                    }
                }
                Assert-True ($diagBtn.Right -le ($diagHeader.ClientSize.Width + 1)) `
                    "[$Tag] 診斷展開按鈕超出標題列右邊界"
                if ($diagBody.Visible) {
                    Assert-True ($diagBody.Height -ge 300) "[$Tag] 展開後診斷區塊過矮：$($diagBody.Height)"
                }
                else {
                    Assert-True ($diagCard.RowStyles[1].Height -le 1) "[$Tag] 收合時診斷列高應為 0，實際 $($diagCard.RowStyles[1].Height)"
                }
                foreach ($b in $buttons.Controls) {
                    Assert-True ($b.Right -le ($buttons.ClientSize.Width + 1) -and $b.Bottom -le ($buttons.ClientSize.Height + 1) -and ($buttons.Top + $b.Bottom) -le ($actionBar.ClientSize.Height + 1)) `
                        "[$Tag] 底部按鈕「$($b.Text)」被裁切"
                }
                $imeBtnsRow = $imeCard.Controls[2]
                Assert-True ($imeBtnsRow.Controls.Count -eq 1) "[$Tag] 輸入法卡片應僅保留「設為預設」單一按鈕，實際 $($imeBtnsRow.Controls.Count) 顆"
                foreach ($ib in $imeBtnsRow.Controls) {
                    Assert-True ($ib.Right -le ($imeBtnsRow.ClientSize.Width + 1) -and $ib.Bottom -le ($imeBtnsRow.ClientSize.Height + 1)) `
                        "[$Tag] 輸入法按鈕「$($ib.Text)」被裁切"
                    Assert-True ($ib.Text -notmatch "微軟注音|新注音|移除|裝回") `
                        "[$Tag] 輸入法卡片不應保留「$($ib.Text)」按鈕"
                }
            }

            foreach ($expand in @($false, $true)) {
                if ($expand -and -not $diagBody.Visible) {
                    $onClickMethod.Invoke($diagBtn, @([EventArgs]::Empty))
                }
                foreach ($sz in @(@(800, 560), @(900, 620), @(1020, 700), @(1280, 800), @(800, 560))) {
                    $layoutForm.Size = New-Object System.Drawing.Size($sz[0], $sz[1])
                    & $assertLayoutState ("expand=$expand-$($sz[0])x$($sz[1])")
                }
            }

            $layoutForm.WindowState = [System.Windows.Forms.FormWindowState]::Maximized
            & $assertLayoutState "maximized"
            $layoutForm.WindowState = [System.Windows.Forms.FormWindowState]::Normal
            $layoutForm.Size = New-Object System.Drawing.Size(1020, 700)
            & $assertLayoutState "restored-1020x700"

            # 模擬切換所有側欄分頁，確認標題列與側欄無裁切或重疊
            for ($pi = 0; $pi -lt $navList.Controls.Count; $pi++) {
                $navBtn = $navList.Controls[$pi].Controls[1]
                $onClickMethod.Invoke($navBtn, @([EventArgs]::Empty))
                [System.Windows.Forms.Application]::DoEvents()
                $hs = $headerPanel.Controls[0]
                $hb = $headerPanel.Controls[1]
                Assert-True ($hb.Right -le ($headerPanel.ClientSize.Width + 1) -and $hs.Right -le ($hb.Left + 1)) `
                    "[page=$pi] 切換分頁「$($navBtn.Text)」後標題列異常"
            }
            # 切回狀態分頁做 1.5x DPI 縮放模擬
            $onClickMethod.Invoke($navList.Controls[0].Controls[1], @([EventArgs]::Empty))
            $layoutForm.Scale((New-Object System.Drawing.SizeF(1.5, 1.5)))
            & $assertLayoutState "scale-1.5x"
            $layoutForm.Scale((New-Object System.Drawing.SizeF([float](1.0 / 1.5), [float](1.0 / 1.5))))
            & $assertLayoutState "scale-back-1.0x"
        }
        finally {
            $layoutForm.Close()
            $layoutForm.Dispose()
        }
    }
}
finally {
    $env:APPDATA = $oldAppDataLayout
    $env:LOCALAPPDATA = $oldLocalAppDataLayout
    Remove-Item -LiteralPath $layoutWrapper -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $layoutSandbox -Recurse -Force -ErrorAction SilentlyContinue
}

# --- 7. 圖示路徑、PNG/BMP ICO、品牌徽章縮放、回退與資源釋放 ----------------
Assert-True ($shellText -match [regex]::Escape('function Get-FastBopomofoIconPath')) "控制台缺少 Get-FastBopomofoIconPath"
Assert-True ($shellText -match [regex]::Escape('function New-FastBopomofoShellIcons')) "控制台缺少 New-FastBopomofoShellIcons"
Assert-True ($shellText -match [regex]::Escape('$form.Icon = $panelState.AppIcon')) "表單沒有套用載入的 AppIcon"
Assert-True ($shellText -match [regex]::Escape('$panelState.TrayIconImage')) "系統列圖示沒有套用 TrayIconImage"
Assert-True ($shellText -match [regex]::Escape('[System.Drawing.SystemIcons]::Application')) "系統列圖示缺少預設回退"
Assert-True ($shellText -match [regex]::Escape('$panelState.BrandBadgeImage')) "側欄品牌徽章沒有套用 BrandBadgeImage"
Assert-True ($shellText -match [regex]::Escape('$panelState.DisposeAssets')) "控制台缺少統一的圖示資源釋放機制"
Assert-True ($shellText -match [regex]::Escape('$trayIcon.Icon = $null')) "退出時應先解除系統列圖示參照再釋放"
Assert-True ($shellText -match [regex]::Escape('$form.Icon = $null')) "退出時應先解除表單圖示參照再釋放"
Assert-True ($shellText -match [regex]::Escape('$form.Add_Disposed(')) "控制台應在表單釋放時清理圖示資源"

$iconHelperNames = @("Get-FastBopomofoIconPath", "New-FastBopomofoBadgeBitmapFromBytes", "New-FastBopomofoShellIcons")
$iconHelperCode = New-Object System.Collections.Generic.List[string]
foreach ($fnName in $iconHelperNames) {
    $fnAst = $shellAst.Find({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
        $node.Name -eq $fnName
    }, $true)
    Assert-True ($null -ne $fnAst) "在控制台 AST 中找不到函式 $fnName"
    if ($fnAst) { $iconHelperCode.Add($fnAst.Extent.Text) }
}

function New-SmokePngIco([string]$Path, [int[]]$Sizes, [System.Drawing.Color]$Color) {
    $entries = @()
    foreach ($sz in $Sizes) {
        $bmp = New-Object System.Drawing.Bitmap($sz, $sz, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.Clear($Color)
        $g.Dispose()
        $ms = New-Object System.IO.MemoryStream
        $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
        $data = $ms.ToArray()
        $ms.Dispose()
        $bmp.Dispose()
        $entries += [pscustomobject]@{ Size = $sz; Data = $data }
    }
    $out = New-Object System.IO.MemoryStream
    $bw = New-Object System.IO.BinaryWriter($out)
    $bw.Write([uint16]0)
    $bw.Write([uint16]1)
    $bw.Write([uint16]$entries.Count)
    $offset = 6 + (16 * $entries.Count)
    foreach ($e in $entries) {
        $dim = if ($e.Size -ge 256) { [byte]0 } else { [byte]$e.Size }
        $bw.Write($dim); $bw.Write($dim); $bw.Write([byte]0); $bw.Write([byte]0)
        $bw.Write([uint16]1); $bw.Write([uint16]32)
        $bw.Write([uint32]$e.Data.Length); $bw.Write([uint32]$offset)
        $offset += $e.Data.Length
    }
    foreach ($e in $entries) { $bw.Write($e.Data) }
    $bw.Flush()
    [IO.File]::WriteAllBytes($Path, $out.ToArray())
    $bw.Dispose()
    $out.Dispose()
}

function New-SmokeBmpIco([string]$Path, [int[]]$Sizes, [System.Drawing.Color]$Color) {
    $entries = @()
    foreach ($sz in $Sizes) {
        $maskRowBytes = [int]([Math]::Ceiling($sz / 32.0) * 4)
        $xorSize = $sz * $sz * 4
        $andSize = $maskRowBytes * $sz
        $ms = New-Object System.IO.MemoryStream
        $bw = New-Object System.IO.BinaryWriter($ms)
        $bw.Write([uint32]40)
        $bw.Write([int32]$sz)
        $bw.Write([int32]($sz * 2))
        $bw.Write([uint16]1)
        $bw.Write([uint16]32)
        $bw.Write([uint32]0)
        $bw.Write([uint32]($xorSize + $andSize))
        $bw.Write([int32]0); $bw.Write([int32]0)
        $bw.Write([uint32]0); $bw.Write([uint32]0)
        $pixel = [byte[]]@($Color.B, $Color.G, $Color.R, $Color.A)
        for ($i = 0; $i -lt ($sz * $sz); $i++) { $bw.Write($pixel) }
        $bw.Write((New-Object byte[] $andSize))
        $bw.Flush()
        $entries += [pscustomobject]@{ Size = $sz; Data = $ms.ToArray() }
        $bw.Dispose()
        $ms.Dispose()
    }
    $out = New-Object System.IO.MemoryStream
    $bw = New-Object System.IO.BinaryWriter($out)
    $bw.Write([uint16]0)
    $bw.Write([uint16]1)
    $bw.Write([uint16]$entries.Count)
    $offset = 6 + (16 * $entries.Count)
    foreach ($e in $entries) {
        $dim = if ($e.Size -ge 256) { [byte]0 } else { [byte]$e.Size }
        $bw.Write($dim); $bw.Write($dim); $bw.Write([byte]0); $bw.Write([byte]0)
        $bw.Write([uint16]1); $bw.Write([uint16]32)
        $bw.Write([uint32]$e.Data.Length); $bw.Write([uint32]$offset)
        $offset += $e.Data.Length
    }
    foreach ($e in $entries) { $bw.Write($e.Data) }
    $bw.Flush()
    [IO.File]::WriteAllBytes($Path, $out.ToArray())
    $bw.Dispose()
    $out.Dispose()
}

if ($iconHelperCode.Count -eq $iconHelperNames.Count) {
    . ([scriptblock]::Create($iconHelperCode -join "`r`n"))

    $iconSandbox = Join-Path ([IO.Path]::GetTempPath()) ("fastbopomofo-icon-smoke-" + [Guid]::NewGuid().ToString("N"))
    $oldAppDataIcon = $env:APPDATA
    $oldLocalAppDataIcon = $env:LOCALAPPDATA
    try {
        $sandboxPanel = Join-Path $iconSandbox "control_panel"
        $sandboxSourceDir = Join-Path $iconSandbox "pime_module"
        New-Item -ItemType Directory -Path $sandboxPanel -Force | Out-Null
        New-Item -ItemType Directory -Path $sandboxSourceDir -Force | Out-Null
        $env:APPDATA = $iconSandbox
        $env:LOCALAPPDATA = $iconSandbox

        foreach ($dep in @("logging.ps1", "update_check.ps1", "restart_pime.ps1", "input_methods.ps1")) {
            Copy-Item -LiteralPath (Join-Path $panelRoot $dep) -Destination (Join-Path $sandboxPanel $dep) -Force
        }

        $deployedIco = Join-Path $iconSandbox "icon.ico"
        $sourceIco = Join-Path $sandboxSourceDir "icon.ico"
        $pngColor = [System.Drawing.Color]::FromArgb(255, 224, 112, 48)
        $bmpColor = [System.Drawing.Color]::FromArgb(255, 48, 128, 224)

        # 7a. 缺檔時回傳 null
        Assert-True ($null -eq (Get-FastBopomofoIconPath -PanelRoot $sandboxPanel)) "無圖示時 Get-FastBopomofoIconPath 應回傳 null"
        $missingIcons = New-FastBopomofoShellIcons -PanelRoot $sandboxPanel
        Assert-True ($null -eq $missingIcons.FormIcon -and $null -eq $missingIcons.TrayIcon -and $null -eq $missingIcons.BadgeImage) "無圖示時 New-FastBopomofoShellIcons 應全部回傳 null"

        # 7b. 僅來源路徑 pime_module/icon.ico 存在（經典 BMP ICO）
        New-SmokeBmpIco -Path $sourceIco -Sizes @(16, 32) -Color $bmpColor
        Assert-True ((Get-FastBopomofoIconPath -PanelRoot $sandboxPanel) -eq $sourceIco) "應回退解析來源路徑 pime_module/icon.ico"
        $bmpIcons = New-FastBopomofoShellIcons -PanelRoot $sandboxPanel
        try {
            Assert-True ($null -ne $bmpIcons.FormIcon) "BMP ICO 應成功建立 FormIcon"
            Assert-True ($null -ne $bmpIcons.TrayIcon) "BMP ICO 應成功建立 TrayIcon"
            Assert-True ($null -ne $bmpIcons.BadgeImage -and $bmpIcons.BadgeImage.Width -eq 32 -and $bmpIcons.BadgeImage.Height -eq 32) "BMP ICO 應擷取最大 32x32 徽章影像"
            if ($bmpIcons.BadgeImage) {
                $pxBmp = $bmpIcons.BadgeImage.GetPixel(16, 16)
                Assert-True ($pxBmp.R -eq $bmpColor.R -and $pxBmp.G -eq $bmpColor.G -and $pxBmp.B -eq $bmpColor.B) "BMP ICO 徽章像素色彩不符：$($pxBmp.R),$($pxBmp.G),$($pxBmp.B)"
            }
        }
        finally {
            if ($bmpIcons.BadgeImage) { $bmpIcons.BadgeImage.Dispose() }
            if ($bmpIcons.TrayIcon) { $bmpIcons.TrayIcon.Dispose() }
            if ($bmpIcons.FormIcon) { $bmpIcons.FormIcon.Dispose() }
        }

        # 7c. 部署路徑 icon.ico 優先於來源路徑（含 256x256 PNG ICO）
        New-SmokePngIco -Path $deployedIco -Sizes @(16, 32, 48, 256) -Color $pngColor
        Assert-True ((Get-FastBopomofoIconPath -PanelRoot $sandboxPanel) -eq $deployedIco) "部署路徑 control_panel 上層 icon.ico 應優先於來源路徑"
        $pngIcons = New-FastBopomofoShellIcons -PanelRoot $sandboxPanel
        try {
            Assert-True ($null -ne $pngIcons.FormIcon) "PNG ICO 應成功建立 FormIcon"
            Assert-True ($null -ne $pngIcons.TrayIcon) "PNG ICO 應成功建立 TrayIcon"
            Assert-True ($null -ne $pngIcons.BadgeImage -and $pngIcons.BadgeImage.Width -eq 256 -and $pngIcons.BadgeImage.Height -eq 256) "PNG ICO 應擷取最大 256x256 徽章影像"
            if ($pngIcons.BadgeImage) {
                $pxPng = $pngIcons.BadgeImage.GetPixel(128, 128)
                Assert-True ($pxPng.R -eq $pngColor.R -and $pxPng.G -eq $pngColor.G -and $pxPng.B -eq $pngColor.B) "PNG ICO 徽章像素色彩不符：$($pxPng.R),$($pxPng.G),$($pxPng.B)"
            }
        }
        finally {
            if ($pngIcons.BadgeImage) { $pngIcons.BadgeImage.Dispose() }
            if ($pngIcons.TrayIcon) { $pngIcons.TrayIcon.Dispose() }
            if ($pngIcons.FormIcon) { $pngIcons.FormIcon.Dispose() }
        }

        # 7d. 損毀檔案應安全回退為 null，不得丟出例外
        [IO.File]::WriteAllBytes($deployedIco, [byte[]](1, 2, 3, 4, 5, 6, 7, 8))
        $corruptIcons = New-FastBopomofoShellIcons -PanelRoot $sandboxPanel
        Assert-True ($null -eq $corruptIcons.FormIcon -and $null -eq $corruptIcons.TrayIcon -and $null -eq $corruptIcons.BadgeImage) "損毀的 icon.ico 應安全回退為 null"

        # 7e. 隔離外殼視窗端對端測試（部署路徑 / 來源路徑 / 缺檔 / 損毀 / 1.5x 縮放 / 不鎖檔）
        $shellSrcIcon = [IO.File]::ReadAllText($shell, [Text.UTF8Encoding]::new($false))
        $noShowIdxIcon = $shellSrcIcon.LastIndexOf("if (`$NoShow) {")
        $iconWrapper = Join-Path $sandboxPanel "FastBopomofoControlPanel.smoke.ps1"
        [IO.File]::WriteAllText($iconWrapper, $shellSrcIcon.Substring(0, $noShowIdxIcon) + "`r`nreturn `$form", [Text.UTF8Encoding]::new($true))

        $probeDefaultForm = New-Object System.Windows.Forms.Form
        $defaultFormIconHandle = $probeDefaultForm.Icon.Handle
        $probeDefaultForm.Dispose()

        $runIconCase = {
            param([string]$CaseName, [bool]$ExpectIcon, [System.Drawing.Color]$ExpectColor, [bool]$DeleteWhileOpen)
            $f = & $iconWrapper -NoShow
            try {
                $f.Opacity = 0
                $f.ShowInTaskbar = $false
                $f.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
                $f.Location = New-Object System.Drawing.Point(-3000, -3000)
                $f.Show()
                [System.Windows.Forms.Application]::DoEvents()

                $sl = $f.Controls[0]
                $sb = $sl.Controls[0]
                $bp = $sb.Controls[0]
                $badge = $bp.Controls[0]

                if ($ExpectIcon) {
                    Assert-True ($null -ne $f.Icon -and $f.Icon.Handle -ne $defaultFormIconHandle) "[$CaseName] 表單應套用 icon.ico"
                    Assert-True ($badge.Text -eq "") "[$CaseName] 套用圖示時品牌徽章不應顯示文字「注」"
                    $b1 = New-Object System.Drawing.Bitmap($badge.Width, $badge.Height)
                    try {
                        $badge.DrawToBitmap($b1, (New-Object System.Drawing.Rectangle(0, 0, $badge.Width, $badge.Height)))
                        $c1 = $b1.GetPixel([int]($badge.Width / 2), [int]($badge.Height / 2))
                        Assert-True ([Math]::Abs($c1.R - $ExpectColor.R) -le 6 -and [Math]::Abs($c1.G - $ExpectColor.G) -le 6 -and [Math]::Abs($c1.B - $ExpectColor.B) -le 6) `
                            "[$CaseName] 1.0x 品牌徽章未繪出預期圖示色彩：$($c1.R),$($c1.G),$($c1.B)"
                    }
                    finally { $b1.Dispose() }

                    $wBefore = $badge.Width
                    $f.Scale((New-Object System.Drawing.SizeF(1.5, 1.5)))
                    [System.Windows.Forms.Application]::DoEvents()
                    Assert-True ([Math]::Abs($badge.Width - $badge.Height) -le 1) "[$CaseName] 1.5x 縮放後品牌徽章應保持正方形：$($badge.Width)x$($badge.Height)"
                    Assert-True ($badge.Width -gt $wBefore) "[$CaseName] 1.5x 縮放後品牌徽章應等比放大：$wBefore -> $($badge.Width)"
                    $b2 = New-Object System.Drawing.Bitmap($badge.Width, $badge.Height)
                    try {
                        $badge.DrawToBitmap($b2, (New-Object System.Drawing.Rectangle(0, 0, $badge.Width, $badge.Height)))
                        $c2 = $b2.GetPixel([int]($badge.Width / 2), [int]($badge.Height / 2))
                        Assert-True ([Math]::Abs($c2.R - $ExpectColor.R) -le 6 -and [Math]::Abs($c2.G - $ExpectColor.G) -le 6 -and [Math]::Abs($c2.B - $ExpectColor.B) -le 6) `
                            "[$CaseName] 1.5x 品牌徽章未繪出預期圖示色彩：$($c2.R),$($c2.G),$($c2.B)"
                    }
                    finally { $b2.Dispose() }

                    if ($DeleteWhileOpen -and (Test-Path -LiteralPath $deployedIco)) {
                        Remove-Item -LiteralPath $deployedIco -Force
                        Assert-True (-not (Test-Path -LiteralPath $deployedIco)) "[$CaseName] 控制台開啟期間不應鎖定 icon.ico"
                    }
                }
                else {
                    Assert-True ($null -ne $f.Icon -and $f.Icon.Handle -eq $defaultFormIconHandle) "[$CaseName] 缺檔或損毀時表單應維持 WinForms 預設圖示"
                    Assert-True ($badge.Text -eq "注") "[$CaseName] 缺檔或損毀時品牌徽章應回退顯示「注」"
                }
            }
            finally {
                $f.Close()
                $f.Dispose()
            }
        }

        New-SmokePngIco -Path $deployedIco -Sizes @(16, 32, 48, 256) -Color $pngColor
        & $runIconCase "deployed-png-ico" $true $pngColor $true

        Remove-Item -LiteralPath $deployedIco -Force -ErrorAction SilentlyContinue
        & $runIconCase "source-bmp-ico" $true $bmpColor $false

        Remove-Item -LiteralPath $sourceIco -Force -ErrorAction SilentlyContinue
        & $runIconCase "missing-ico-fallback" $false ([System.Drawing.Color]::Empty) $false

        [IO.File]::WriteAllBytes($deployedIco, [byte[]](9, 8, 7, 6, 5, 4, 3, 2, 1))
        & $runIconCase "corrupt-ico-fallback" $false ([System.Drawing.Color]::Empty) $false
    }
    finally {
        $env:APPDATA = $oldAppDataIcon
        $env:LOCALAPPDATA = $oldLocalAppDataIcon
        Remove-Item -LiteralPath $iconSandbox -Recurse -Force -ErrorAction SilentlyContinue
    }
}

if ($failures.Count -gt 0) {
    foreach ($failure in $failures) { Write-Output "FAIL: $failure" }
    throw "control_panel_smoke 有 $($failures.Count) 項失敗。"
}
Write-Output "PASS: 控制台外殼、$moduleCount 個模組、按鍵表與 Python 原始碼一致、壞模組隔離、多尺寸與縮放排版、圖示套用與回退"
