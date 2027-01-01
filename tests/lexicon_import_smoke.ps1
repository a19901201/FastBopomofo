# 個人詞庫「匯入微軟詞庫」功能與排版煙霧測試。
#
# 全程使用隔離暫存目錄、mock import_ms_ime.py 與 mock 對話框/PIME 控制，
# 不開啟真實對話框、不觸碰真實 PIME 或使用者個人詞庫。
$ErrorActionPreference = "Stop"

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$failures = New-Object System.Collections.Generic.List[string]
function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { $failures.Add($Message) }
}

$projectRoot = Split-Path -Parent $PSScriptRoot
$modulePath = Join-Path $projectRoot "control_panel/modules/20-lexicon.ps1"
if (-not (Test-Path -LiteralPath $modulePath)) {
    throw "找不到個人詞庫模組：$modulePath"
}

$python = (Get-Command python -ErrorAction SilentlyContinue).Source
if (-not $python) {
    throw "找不到 python，無法驗證匯入微軟詞庫接線"
}

$onClick = [System.Windows.Forms.Control].GetMethod(
    "OnClick",
    [System.Reflection.BindingFlags]::Instance -bor [System.Reflection.BindingFlags]::NonPublic
)
function Invoke-Click {
    param($Button)
    $onClick.Invoke($Button, @([EventArgs]::Empty))
}

function Get-AllDescendants {
    param($Control)
    $list = @()
    foreach ($child in $Control.Controls) {
        $list += $child
        if ($child -is [System.Windows.Forms.TabControl]) {
            foreach ($tp in $child.TabPages) {
                $list += $tp
                $list += Get-AllDescendants $tp
            }
        }
        elseif ($child.Controls.Count -gt 0) {
            $list += Get-AllDescendants $child
        }
    }
    return $list
}

function Get-PageParts {
    param($RootControl)
    $tabControl = Get-AllDescendants $RootControl | Where-Object { $_ -is [System.Windows.Forms.TabControl] } | Select-Object -First 1
    $phrasesPage = $tabControl.TabPages[0]
    $pinsPage = $tabControl.TabPages[1]
    $pItems = Get-AllDescendants $phrasesPage
    $pinItems = Get-AllDescendants $pinsPage
    $bottomHost = $pItems | Where-Object { $_ -is [System.Windows.Forms.TableLayoutPanel] -and $_.RowCount -eq 2 } | Select-Object -First 1
    $bottomFlow = $bottomHost.Controls | Where-Object { $_ -is [System.Windows.Forms.FlowLayoutPanel] } | Select-Object -First 1
    $statusLabel = $bottomHost.Controls | Where-Object { $_ -is [System.Windows.Forms.Label] } | Select-Object -First 1
    $grid = $pItems | Where-Object { $_ -is [System.Windows.Forms.DataGridView] } | Select-Object -First 1
    $importBtn = $pItems | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Text -eq "匯入微軟詞庫" } | Select-Object -First 1
    $pinsImportBtn = $pinItems | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Text -eq "匯入微軟詞庫" } | Select-Object -First 1
    $deleteBtn = $pItems | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Text -eq "刪除選取的列" } | Select-Object -First 1
    return [pscustomobject]@{
        TabControl    = $tabControl
        PhrasesPage   = $phrasesPage
        PinsPage      = $pinsPage
        BottomHost    = $bottomHost
        BottomFlow    = $bottomFlow
        StatusLabel   = $statusLabel
        Grid          = $grid
        ImportBtn     = $importBtn
        PinsImportBtn = $pinsImportBtn
        DeleteBtn     = $deleteBtn
    }
}

$sandbox = Join-Path ([IO.Path]::GetTempPath()) ("lexicon-import-" + [Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $sandbox -Force | Out-Null
$utf8NoBom = New-Object Text.UTF8Encoding($false)

try {
    $stateRoot = Join-Path $sandbox "state dir"
    $moduleRoot = Join-Path $sandbox "module"
    $emptyModuleRoot = Join-Path $sandbox "empty_module"
    $backupRoot = Join-Path $sandbox "backups"
    New-Item -ItemType Directory -Path $stateRoot -Force | Out-Null
    New-Item -ItemType Directory -Path $moduleRoot -Force | Out-Null
    New-Item -ItemType Directory -Path $emptyModuleRoot -Force | Out-Null
    New-Item -ItemType Directory -Path $backupRoot -Force | Out-Null

    $phrasesPath = Join-Path $stateRoot "phrases.json"
    $pinsPath = Join-Path $stateRoot "pins.json"
    $importFile = Join-Path $sandbox "我的微軟 詞庫.txt"
    $eventsLog = Join-Path $sandbox "events.log"
    $modeFile = Join-Path $sandbox "mode.txt"
    $backupFile = Join-Path $backupRoot "phrases.backup.json"

    [IO.File]::WriteAllText($phrasesPath, '{"ㄉㄧㄢˋ ㄏㄨㄚˋ":"電話"}', $utf8NoBom)
    [IO.File]::WriteAllText($pinsPath, '{}', $utf8NoBom)
    [IO.File]::WriteAllText($importFile, "電腦`tㄉㄧㄢˋ ㄋㄠˇ`n", $utf8NoBom)

    # Mock import_ms_ime.py：嚴格遵守單行 ASCII JSON (ensure_ascii=True) 合約，
    # 並把實際呼叫參數寫入 events.log 供斷言檢查。
    $mockPy = @'
import json
import os
import sys

args = sys.argv[1:]
file_path = args[0] if args else ""
apply = "--apply" in args
state_root = ""
if "--state-root" in args:
    idx = args.index("--state-root")
    if idx + 1 < len(args):
        state_root = args[idx + 1]

events_path = os.environ.get("MOCK_EVENTS_LOG", "")
mode_path = os.environ.get("MOCK_MODE_FILE", "")
backup_path = os.environ.get("MOCK_BACKUP_PATH", "")
mode = open(mode_path, "r", encoding="utf-8").read().strip() if mode_path and os.path.exists(mode_path) else "normal"

if events_path:
    with open(events_path, "a", encoding="utf-8") as fh:
        fh.write(json.dumps({
            "kind": "apply" if apply else "preview",
            "file": file_path,
            "state_root": state_root,
            "apply": apply,
        }, ensure_ascii=True) + "\n")

def emit(obj, code=0):
    sys.stdout.write(json.dumps(obj, ensure_ascii=True) + "\n")
    sys.exit(code)

if mode == "no_added":
    emit({
        "added": 0,
        "duplicates": 2,
        "conflicts": 1,
        "invalid": 1,
        "samples": ["\u3109\u3127\u3122\u02cb \u310a\u3120\u02c7 -> \u96fb\u8166"],
        "invalid_lines": [5],
        "backup": "",
        "error": "",
    }, 0)

if mode == "multiline":
    sys.stdout.write("extra line\n")
    emit({
        "added": 1,
        "duplicates": 0,
        "conflicts": 0,
        "invalid": 0,
        "samples": [],
        "invalid_lines": [],
        "backup": "",
        "error": "",
    }, 0)

if mode == "preview_stderr":
    sys.stderr.write("mock stderr failure\n")
    sys.exit(3)

if mode == "apply_fail" and apply:
    emit({
        "added": 0,
        "duplicates": 0,
        "conflicts": 0,
        "invalid": 0,
        "samples": [],
        "invalid_lines": [],
        "backup": "",
        "error": "\u6a21\u64ec\u5beb\u5165\u5931\u6557",
    }, 1)

if mode == "apply_fail_exit2" and apply:
    emit({
        "added": 0,
        "duplicates": 0,
        "conflicts": 0,
        "invalid": 0,
        "samples": [],
        "invalid_lines": [],
        "backup": "",
        "error": "\u6a21\u64ec\u932f\u8aa4",
    }, 2)

if apply and state_root:
    phrases_path = os.path.join(state_root, "phrases.json")
    data = {}
    if os.path.exists(phrases_path):
        with open(phrases_path, "r", encoding="utf-8") as fh:
            data = json.load(fh)
    if backup_path:
        with open(backup_path, "w", encoding="utf-8") as fh:
            json.dump(data, fh, ensure_ascii=False)
    data["\u3109\u3127\u3122\u02cb \u310a\u3120\u02c7"] = "\u96fb\u8166"
    with open(phrases_path, "w", encoding="utf-8") as fh:
        json.dump(data, fh, ensure_ascii=False)

emit({
    "added": 2,
    "duplicates": 1,
    "conflicts": 1,
    "invalid": 1,
    "skipped_capacity": 3,
    "samples": [
        "\u3109\u3127\u3122\u02cb \u310a\u3120\u02c7 -> \u96fb\u8166",
        "\u3109\u3127\u3122\u02cb \u310f\u3128\u3125 -> \u96fb\u8996",
    ],
    "invalid_lines": [4],
    "backup": backup_path if apply else "",
    "error": "",
}, 0)
'@
    [IO.File]::WriteAllText((Join-Path $moduleRoot "import_ms_ime.py"), $mockPy, $utf8NoBom)

    $oldEventsEnv = $env:MOCK_EVENTS_LOG
    $oldModeEnv = $env:MOCK_MODE_FILE
    $oldBackupEnv = $env:MOCK_BACKUP_PATH
    $env:MOCK_EVENTS_LOG = $eventsLog
    $env:MOCK_MODE_FILE = $modeFile
    $env:MOCK_BACKUP_PATH = $backupFile

    $definition = & $modulePath
    if ($definition -is [array]) { $definition = $definition[-1] }

    function New-TestHarness {
        param(
            [string]$ModRoot = $moduleRoot,
            [bool]$PimeRunning = $true,
            [bool]$StopSucceeds = $true,
            [bool]$StartSucceeds = $true,
            [bool]$OmitRestartPime = $false
        )
        $eventsPathLocal = $eventsLog
        $encLocal = $utf8NoBom
        $state = @{
            PickerCalls  = 0
            PickPath     = $importFile
            Confirms     = New-Object System.Collections.Generic.List[object]
            ConfirmQueue = New-Object System.Collections.Generic.Queue[bool]
            Messages     = New-Object System.Collections.Generic.List[object]
            Running      = $PimeRunning
            StopOk       = $StopSucceeds
            StartOk      = $StartSucceeds
            RestartCalls = 0
            UiEvents     = New-Object System.Collections.Generic.List[string]
        }
        $restartFn = {
            param([string]$LauncherPath, [scriptblock]$WhileStopped)
            $state.RestartCalls++
            if ($eventsPathLocal) {
                [IO.File]::AppendAllText($eventsPathLocal, '{"kind":"stop"}' + "`n", $encLocal)
            }
            $state.UiEvents.Add("stop")
            if (-not $state.StopOk) {
                return @{ Success = $false; Message = "（測試）PIME 仍在執行。" }
            }
            $state.Running = $false
            $wsErr = $null
            if ($WhileStopped) {
                try { & $WhileStopped }
                catch { $wsErr = $_ }
            }
            if ($eventsPathLocal) {
                [IO.File]::AppendAllText($eventsPathLocal, '{"kind":"start"}' + "`n", $encLocal)
            }
            $state.UiEvents.Add("start")
            if ($null -ne $wsErr) { throw $wsErr }
            if ($state.StartOk) {
                $state.Running = $true
                return @{ Success = $true; Message = "（測試）PIME 已重啟。" }
            }
            return @{ Success = $false; Message = "（測試）PIMELauncher 啟動後立刻結束，請重新開機。" }
        }.GetNewClosure()
        $ctx = [pscustomobject]@{
            StateRoot           = $stateRoot
            BackupRoot          = $backupRoot
            PimeRoot            = $null
            ModuleRoot          = $ModRoot
            PythonPath          = $python
            LauncherPath        = Join-Path $sandbox "fake-PIMELauncher.exe"
            PhrasesPath         = $phrasesPath
            PinsPath            = $pinsPath
            RestartPime         = if ($OmitRestartPime) { $null } else { $restartFn }
            UiFont              = New-Object System.Drawing.Font("Microsoft JhengHei UI", 9)
            MonoFont            = New-Object System.Drawing.Font("Consolas", 9)
            PickImportFile      = {
                $state.PickerCalls++
                return $state.PickPath
            }.GetNewClosure()
            ConfirmImportAction = {
                param([string]$msg, [string]$cap, [string]$icon)
                $state.Confirms.Add([pscustomobject]@{ Message = $msg; Caption = $cap; Icon = $icon })
                if ($state.ConfirmQueue.Count -gt 0) { return [bool]$state.ConfirmQueue.Dequeue() }
                return $false
            }.GetNewClosure()
            ShowImportMessage   = {
                param([string]$msg, [string]$cap, [string]$icon)
                $state.Messages.Add([pscustomobject]@{ Message = $msg; Caption = $cap; Icon = $icon })
            }.GetNewClosure()
            IsPimeRunning       = {
                param([string]$lp)
                return [bool]$state.Running
            }.GetNewClosure()
        }
        $ctrl = & $definition.Build $ctx
        $parts = Get-PageParts $ctrl
        return [pscustomobject]@{ Control = $ctrl; Parts = $parts; State = $state; Context = $ctx }
    }

    function Reset-Events {
        param([string]$Mode = "normal")
        Remove-Item -LiteralPath $eventsLog -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $backupFile -Force -ErrorAction SilentlyContinue
        [IO.File]::WriteAllText($modeFile, $Mode, $utf8NoBom)
        [IO.File]::WriteAllText($phrasesPath, '{"ㄉㄧㄢˋ ㄏㄨㄚˋ":"電話"}', $utf8NoBom)
    }

    function Read-EventKinds {
        if (-not (Test-Path -LiteralPath $eventsLog)) { return @() }
        return @(Get-Content -LiteralPath $eventsLog -Encoding UTF8 | Where-Object { $_.Trim() } | ForEach-Object {
            ($_ | ConvertFrom-Json).kind
        })
    }

    function Read-EventObjects {
        if (-not (Test-Path -LiteralPath $eventsLog)) { return @() }
        return @(Get-Content -LiteralPath $eventsLog -Encoding UTF8 | Where-Object { $_.Trim() } | ForEach-Object {
            $_ | ConvertFrom-Json
        })
    }

    # --- 1. 按鈕可見性與多尺寸 / 1.5x DPI 防跑版 ---------------------------
    $layoutHarness = New-TestHarness
    $form = New-Object System.Windows.Forms.Form
    $form.Opacity = 0
    $form.ShowInTaskbar = $false
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
    $form.Location = New-Object System.Drawing.Point(-3000, -3000)
    $form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None
    $form.Controls.Add($layoutHarness.Control)
    try {
        $form.Show()
        [System.Windows.Forms.Application]::DoEvents()
        $parts = $layoutHarness.Parts

        Assert-True ($null -ne $parts.ImportBtn) "詞組頁找不到「匯入微軟詞庫」按鈕"
        Assert-True ($null -ne $parts.ImportBtn -and $parts.ImportBtn.Visible) "詞組頁「匯入微軟詞庫」按鈕應為可見"
        Assert-True ($null -ne $parts.PinsImportBtn -and -not $parts.PinsImportBtn.Visible) "排名鎖定頁不應顯示「匯入微軟詞庫」按鈕"

        $checkLayout = {
            param([string]$Tag)
            [System.Windows.Forms.Application]::DoEvents()
            $parts.StatusLabel.Text = "已匯入：新增 2、重複 1、衝突 1、無效 1。備份：$backupFile。PIME 已恢復執行。"
            [System.Windows.Forms.Application]::DoEvents()

            $bh = $parts.BottomHost
            $bf = $parts.BottomFlow
            Assert-True ($bf.Right -le ($bh.ClientSize.Width + 1)) "[$Tag] 底部按鈕列超出右邊界：$($bf.Right) > $($bh.ClientSize.Width)"
            Assert-True ($parts.StatusLabel.Right -le ($bh.ClientSize.Width + 1)) "[$Tag] 狀態列超出右邊界：$($parts.StatusLabel.Right) > $($bh.ClientSize.Width)"
            $visBtns = @($bf.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Visible })
            foreach ($btn in $visBtns) {
                Assert-True ($btn.Right -le ($bf.ClientSize.Width + 1)) "[$Tag] 按鈕「$($btn.Text)」超出右邊界：$($btn.Right) > $($bf.ClientSize.Width)"
                Assert-True ($btn.Bottom -le ($bf.ClientSize.Height + 1)) "[$Tag] 按鈕「$($btn.Text)」超出下邊界：$($btn.Bottom) > $($bf.ClientSize.Height)"
                $needW = [System.Windows.Forms.TextRenderer]::MeasureText($btn.Text, $btn.Font).Width
                Assert-True ($needW -le ($btn.Width + 2)) "[$Tag] 按鈕「$($btn.Text)」文字過窄可能被裁切：$needW > $($btn.Width)"
            }
            for ($i = 0; $i -lt $visBtns.Count; $i++) {
                for ($j = $i + 1; $j -lt $visBtns.Count; $j++) {
                    Assert-True (-not $visBtns[$i].Bounds.IntersectsWith($visBtns[$j].Bounds)) `
                        "[$Tag] 按鈕「$($visBtns[$i].Text)」與「$($visBtns[$j].Text)」重疊"
                }
            }
        }

        foreach ($sz in @(@(540, 460), @(760, 620), @(1020, 700))) {
            $form.Size = New-Object System.Drawing.Size($sz[0], $sz[1])
            & $checkLayout "$($sz[0])x$($sz[1])"
        }
        $form.Size = New-Object System.Drawing.Size(760, 620)
        $form.Scale((New-Object System.Drawing.SizeF(1.5, 1.5)))
        & $checkLayout "scale-1.5x"
        $form.Scale((New-Object System.Drawing.SizeF([float](1.0 / 1.5), [float](1.0 / 1.5))))
        & $checkLayout "scale-back-1.0x"
    }
    finally {
        $form.Close()
        $form.Dispose()
    }

    # --- 2. 缺少 import_ms_ime.py -----------------------------------------
    Reset-Events
    $h = New-TestHarness -ModRoot $emptyModuleRoot
    try {
        Invoke-Click $h.Parts.ImportBtn
        Assert-True ($h.Parts.StatusLabel.Text -match "import_ms_ime\.py") "缺工具時狀態應提及 import_ms_ime.py：$($h.Parts.StatusLabel.Text)"
        Assert-True ($h.State.PickerCalls -eq 0) "缺工具時不應開啟選檔對話框"
    }
    finally { $h.Control.Dispose() }

    # --- 3. 保護未儲存編輯：使用者取消 --------------------------------------
    Reset-Events
    $h = New-TestHarness
    try {
        $h.Parts.Grid.Rows[0].Selected = $true
        Invoke-Click $h.Parts.DeleteBtn
        $h.State.ConfirmQueue.Enqueue($false)
        Invoke-Click $h.Parts.ImportBtn
        Assert-True ($h.State.Confirms.Count -eq 1 -and $h.State.Confirms[0].Message -match "尚未儲存") "有未儲存編輯時應先提示確認"
        Assert-True ($h.State.PickerCalls -eq 0) "取消覆蓋未儲存編輯後不應開選檔"
        Assert-True ((Read-EventKinds).Count -eq 0) "取消後不應呼叫 import_ms_ime.py"
        Assert-True ($h.Parts.Grid.Rows.Count -eq 0) "取消後原本的未儲存刪除應保留"
    }
    finally { $h.Control.Dispose() }

    # --- 4. 保護未儲存編輯：同意繼續但在選檔取消 ----------------------------
    Reset-Events
    $h = New-TestHarness
    try {
        $h.Parts.Grid.Rows[0].Selected = $true
        Invoke-Click $h.Parts.DeleteBtn
        $h.State.ConfirmQueue.Enqueue($true)
        $h.State.PickPath = ""
        Invoke-Click $h.Parts.ImportBtn
        Assert-True ($h.State.PickerCalls -eq 1) "同意繼續後應呼叫選檔"
        Assert-True ((Read-EventKinds).Count -eq 0) "選檔取消後不應呼叫工具"
        Assert-True ($h.Parts.StatusLabel.Text -match "已取消") "選檔取消應顯示已取消"
        Assert-True ($h.Parts.Grid.Rows.Count -eq 0) "選檔取消後未儲存狀態應維持"
    }
    finally { $h.Control.Dispose() }

    # --- 5. 預覽後取消（含空格與中文路徑、不停止 PIME） --------------------
    Reset-Events
    $h = New-TestHarness -PimeRunning $true
    try {
        $h.State.ConfirmQueue.Enqueue($false)
        Invoke-Click $h.Parts.ImportBtn
        $events = @(Read-EventObjects)
        Assert-True ($events.Count -eq 1 -and $events[0].kind -eq "preview") "預覽取消應只執行 preview"
        Assert-True ($events[0].state_root -eq $stateRoot) "應明確傳入控制台 StateRoot：$($events[0].state_root)"
        Assert-True ($events[0].file -eq $importFile) "含空格與中文路徑應正確傳遞：$($events[0].file)"
        $previewMsg = $h.State.Confirms[0].Message
        Assert-True ($previewMsg -match "新增：2" -and $previewMsg -match "重複：1" -and $previewMsg -match "衝突：1" -and $previewMsg -match "無效：1") `
            "預覽對話框缺少統計數字：$previewMsg"
        Assert-True ($previewMsg -match "詞庫已滿，略過 3 筆") "預覽對話框缺少 Capacity 略過訊息：$previewMsg"
        Assert-True ($previewMsg -match "電腦" -and $previewMsg -match "無效行號：4") "預覽對話框缺少範例或無效行號：$previewMsg"
        Assert-True ($h.State.RestartCalls -eq 0) "預覽取消不應呼叫 RestartPime"
    }
    finally { $h.Control.Dispose() }

    # --- 6. added=0 不提示確認也不停 PIME -----------------------------------
    Reset-Events -Mode "no_added"
    $h = New-TestHarness -PimeRunning $true
    try {
        Invoke-Click $h.Parts.ImportBtn
        Assert-True ($h.State.Confirms.Count -eq 0) "沒有可新增詞條時不應詢問套用確認"
        Assert-True ($h.State.Messages.Count -eq 1 -and $h.State.Messages[0].Message -match "沒有可新增") "沒有可新增詞條應顯示提示"
        Assert-True ($h.State.RestartCalls -eq 0) "沒有可新增詞條不應呼叫 RestartPime"
        Assert-True ((Read-EventKinds) -join "," -eq "preview") "沒有可新增詞條只應執行 preview"
    }
    finally { $h.Control.Dispose() }

    # --- 7. PIME 無法確認停止時中止，不執行 apply ---------------------------
    Reset-Events
    $h = New-TestHarness -PimeRunning $true -StopSucceeds $false
    try {
        $h.State.ConfirmQueue.Enqueue($true)
        Invoke-Click $h.Parts.ImportBtn
        Assert-True ((Read-EventKinds) -join "," -eq "preview,stop") "無法確認停止時不應執行 apply：$((Read-EventKinds) -join ',')"
        Assert-True ($h.State.RestartCalls -eq 1) "應經由 Context.RestartPime 嘗試停止"
        Assert-True ($h.Parts.StatusLabel.Text -match "無法確認 PIME 已停止") "狀態列應說明無法確認停止：$($h.Parts.StatusLabel.Text)"
    }
    finally { $h.Control.Dispose() }

    # --- 7b. 缺少 Context.RestartPime 時安全中止 ----------------------------
    Reset-Events
    $h = New-TestHarness -PimeRunning $true -OmitRestartPime $true
    try {
        $h.State.ConfirmQueue.Enqueue($true)
        Invoke-Click $h.Parts.ImportBtn
        Assert-True ((Read-EventKinds) -join "," -eq "preview") "缺少 Context.RestartPime 時不應執行 apply：$((Read-EventKinds) -join ',')"
        Assert-True ($h.Parts.StatusLabel.Text -match "找不到 Context\.RestartPime") "狀態列應說明缺少 Context.RestartPime：$($h.Parts.StatusLabel.Text)"
    }
    finally { $h.Control.Dispose() }

    # --- 8. 正常流程：preview -> stop -> apply -> start -> 重載並顯示備份 ---
    Reset-Events
    $h = New-TestHarness -PimeRunning $true
    try {
        $h.State.ConfirmQueue.Enqueue($true)
        Invoke-Click $h.Parts.ImportBtn
        $kinds = (Read-EventKinds) -join ","
        Assert-True ($kinds -eq "preview,stop,apply,start") "執行順序應為 preview,stop,apply,start，實際：$kinds"
        Assert-True ($h.State.RestartCalls -eq 1) "執行中匯入應經由單次 Context.RestartPime -WhileStopped"
        Assert-True ($h.Parts.Grid.Rows.Count -eq 2) "成功後應重新載入詞庫（預期 2 筆，實際 $($h.Parts.Grid.Rows.Count) 筆）"
        Assert-True ($h.Parts.StatusLabel.Text -match [regex]::Escape($backupFile)) "狀態列應顯示備份路徑：$($h.Parts.StatusLabel.Text)"
        Assert-True ($h.Parts.StatusLabel.Text -match "新增 2" -and $h.Parts.StatusLabel.Text -match "重複 1" -and $h.Parts.StatusLabel.Text -match "衝突 1" -and $h.Parts.StatusLabel.Text -match "無效 1") `
            "狀態列應顯示統計結果：$($h.Parts.StatusLabel.Text)"
        Assert-True ($h.State.Messages.Count -eq 1 -and $h.State.Messages[0].Message -match [regex]::Escape($backupFile)) "完成對話框應顯示備份路徑"
        Assert-True ($h.State.Messages[0].Message -match "詞庫已滿，略過 3 筆") "完成對話框缺少 Capacity 略過訊息：$($h.State.Messages[0].Message)"
        Assert-True ($h.State.Messages[0].Icon -eq "Information") "重啟成功時完成對話框應為 Information"
        # 重新載入後 Dirty 應被清除：再點一次並取消選檔不該出現未儲存警告
        $h.State.Confirms.Clear()
        $h.State.PickPath = ""
        Invoke-Click $h.Parts.ImportBtn
        Assert-True ($h.State.Confirms.Count -eq 0) "匯入成功重載後不應再視為有未儲存編輯"
    }
    finally { $h.Control.Dispose() }

    # --- 8b. apply 成功但重啟 PIME 失敗時必須據實警告 -----------------------
    Reset-Events
    $h = New-TestHarness -PimeRunning $true -StartSucceeds $false
    try {
        $h.State.ConfirmQueue.Enqueue($true)
        Invoke-Click $h.Parts.ImportBtn
        $kinds = (Read-EventKinds) -join ","
        Assert-True ($kinds -eq "preview,stop,apply,start") "重啟失敗案例執行順序應為 preview,stop,apply,start，實際：$kinds"
        Assert-True ($h.Parts.Grid.Rows.Count -eq 2) "apply 成功後仍應重新載入詞庫"
        Assert-True ($h.Parts.StatusLabel.Text -match "啟動後立刻結束") "狀態列應據實顯示重啟失敗訊息：$($h.Parts.StatusLabel.Text)"
        Assert-True ($h.State.Messages.Count -eq 1 -and $h.State.Messages[0].Icon -eq "Warning") "重啟失敗時完成對話框應為 Warning"
    }
    finally { $h.Control.Dispose() }

    # --- 9. apply 失敗時仍恢復原本執行中的 PIME -----------------------------
    Reset-Events -Mode "apply_fail"
    $h = New-TestHarness -PimeRunning $true
    try {
        $h.State.ConfirmQueue.Enqueue($true)
        Invoke-Click $h.Parts.ImportBtn
        $kinds = (Read-EventKinds) -join ","
        Assert-True ($kinds -eq "preview,stop,apply,start") "apply 失敗仍須恢復 PIME，實際：$kinds"
        Assert-True ($h.State.Running -eq $true) "apply 失敗後 PIME 狀態應恢復為執行中"
        Assert-True ($h.Parts.StatusLabel.Text -match "模擬寫入失敗" -and $h.Parts.StatusLabel.Text -match "已重啟") `
            "apply 失敗應顯示錯誤與重啟訊息：$($h.Parts.StatusLabel.Text)"
        Assert-True ($h.Parts.Grid.Rows.Count -eq 1) "apply 失敗不應重新載入或清空詞庫"
    }
    finally { $h.Control.Dispose() }

    # --- 10. PIME 原先未執行，apply 失敗維持停止 ----------------------------
    Reset-Events -Mode "apply_fail_exit2"
    $h = New-TestHarness -PimeRunning $false
    try {
        $h.State.ConfirmQueue.Enqueue($true)
        Invoke-Click $h.Parts.ImportBtn
        $kinds = (Read-EventKinds) -join ","
        Assert-True ($kinds -eq "preview,apply") "原先未執行時不應 stop 或 start，實際：$kinds"
        Assert-True ($h.State.RestartCalls -eq 0) "原先未執行時不應呼叫 RestartPime"
        Assert-True ($h.Parts.StatusLabel.Text -match "模擬錯誤" -and $h.Parts.StatusLabel.Text -match "維持停止") `
            "狀態列應顯示錯誤與維持停止：$($h.Parts.StatusLabel.Text)"
    }
    finally { $h.Control.Dispose() }

    # --- 11. PIME 原先未執行，apply 成功維持停止並重載 ----------------------
    Reset-Events
    $h = New-TestHarness -PimeRunning $false
    try {
        $h.State.ConfirmQueue.Enqueue($true)
        Invoke-Click $h.Parts.ImportBtn
        $kinds = (Read-EventKinds) -join ","
        Assert-True ($kinds -eq "preview,apply") "原先未執行且成功時不應啟動 PIME，實際：$kinds"
        Assert-True ($h.State.RestartCalls -eq 0) "原先未執行時不應呼叫 RestartPime"
        Assert-True ($h.Parts.Grid.Rows.Count -eq 2) "成功後應重新載入詞庫"
        Assert-True ($h.Parts.StatusLabel.Text -match [regex]::Escape($backupFile) -and $h.Parts.StatusLabel.Text -match "維持停止") `
            "狀態列應顯示備份與維持停止：$($h.Parts.StatusLabel.Text)"
    }
    finally { $h.Control.Dispose() }

    # --- 12. 異常輸出合約（多行 stdout / stderr 非零退出） ------------------
    Reset-Events -Mode "multiline"
    $h = New-TestHarness -PimeRunning $true
    try {
        Invoke-Click $h.Parts.ImportBtn
        Assert-True ($h.Parts.StatusLabel.Text -match "預期單行 JSON") "多行 stdout 應被拒絕：$($h.Parts.StatusLabel.Text)"
        Assert-True ($h.State.RestartCalls -eq 0) "預覽格式錯誤不應呼叫 RestartPime"
    }
    finally { $h.Control.Dispose() }

    Reset-Events -Mode "preview_stderr"
    $h = New-TestHarness -PimeRunning $true
    try {
        Invoke-Click $h.Parts.ImportBtn
        Assert-True ($h.Parts.StatusLabel.Text -match "mock stderr failure") "非零退出無 stdout 時應顯示 stderr：$($h.Parts.StatusLabel.Text)"
        Assert-True ($h.State.RestartCalls -eq 0) "預覽失敗不應呼叫 RestartPime"
    }
    finally { $h.Control.Dispose() }
}
finally {
    $env:MOCK_EVENTS_LOG = $oldEventsEnv
    $env:MOCK_MODE_FILE = $oldModeEnv
    $env:MOCK_BACKUP_PATH = $oldBackupEnv
    Remove-Item -LiteralPath $sandbox -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures.Count -gt 0) {
    foreach ($failure in $failures) { Write-Output "FAIL: $failure" }
    throw "lexicon_import_smoke 有 $($failures.Count) 項失敗。"
}
Write-Output "PASS: 匯入微軟詞庫按鈕可見防跑版、未儲存編輯保護、預覽確認、PIME 停啟恢復、失敗回報與重載備份全部通過"
