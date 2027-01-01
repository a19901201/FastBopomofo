# 極速注音 控制台
#
# 一個殼，加上 modules\ 底下各自獨立的分頁模組。殼不知道任何一個模組在做什麼：
# 它只負責找出模組、依序載入、把每個模組回傳的控制項放進分頁。
#
# 模組合約：modules\*.ps1 執行後必須輸出一個雜湊表
#     @{ Name = "分頁標題"; Order = 10; Build = { param($Context) <控制項> } }
# Build 收到共用的 $Context（路徑、狀態），回傳一個 Windows.Forms.Control。
# 任何一個模組載入或建構失敗，只有那一個分頁變成錯誤訊息，其餘照常運作。
#
# WinForms 而非 tkinter：PIME 內建的 Python 沒有 tkinter，終端使用者機器上
# 不保證有 Python。.NET Framework 則是 Windows 一定有的。與 feedback-report.ps1
# 同一套做法。
[CmdletBinding()]
param(
    # 測試用：建好視窗與所有分頁就結束，不進入訊息迴圈。
    [switch]$NoShow
)

$ErrorActionPreference = "Stop"

# WinForms 需要 STA。powershell.exe 預設就是 STA，但從別的宿主叫起來不一定，
# 所以自己確認並重啟，而不是讓它在建立控制項時才丟出難懂的錯誤。
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne "STA") {
    $arguments = @(
        "-NoProfile", "-ExecutionPolicy", "Bypass", "-STA",
        "-File", "`"$PSCommandPath`""
    )
    if ($NoShow) { $arguments += "-NoShow" }
    $process = Start-Process -FilePath (Get-Process -Id $PID).Path `
        -ArgumentList $arguments -PassThru -Wait
    exit $process.ExitCode
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

# 重啟 PIME 一律走這裡。它會確認行程真的活著，並在失敗時據實回報 ——
# 先前各模組自己 Stop+Start 又不檢查，害使用者的輸入法整個消失卻顯示成功。
. (Join-Path $PSScriptRoot "logging.ps1")
. (Join-Path $PSScriptRoot "update_check.ps1")
. (Join-Path $PSScriptRoot "restart_pime.ps1")

$script:UiFont = New-Object System.Drawing.Font("Microsoft JhengHei UI", 9)
$script:MonoFont = New-Object System.Drawing.Font("Consolas", 9)

function New-FastBopomofoContext {
    <#
        每個模組共用的路徑與環境。集中在這裡解析，模組就不必各自重複，
        也不會出現寫死的使用者名稱或磁碟機代號。
    #>
    $stateRoot = Join-Path $env:APPDATA "FastBopomofo"
    $backupRoot = if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        Join-Path $env:LOCALAPPDATA (Join-Path "FastBopomofo" "backups")
    } else { $null }
    $installRecordRoot = if (-not [string]::IsNullOrWhiteSpace($env:ProgramData)) {
        Join-Path $env:ProgramData "FastBopomofo"
    } else { $null }

    $pimeRoot = $null
    foreach ($view in @("Registry64", "Registry32")) {
        try {
            $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
                [Microsoft.Win32.RegistryHive]::LocalMachine, $view)
            try {
                $key = $base.OpenSubKey("Software\PIME")
                if ($key) {
                    try {
                        $candidate = $key.GetValue("")
                        if (-not $candidate) { $candidate = $key.GetValue("InstallDir") }
                        # 殘留登錄鍵會指向已刪除的目錄；驗證目錄真的存在才採用。
                        # （0.6.6 的安裝失敗就是只讀值不驗路徑造成的。）
                        if ($candidate -and (Test-Path -LiteralPath $candidate)) {
                            $pimeRoot = $candidate
                            break
                        }
                    }
                    finally { $key.Dispose() }
                }
            }
            finally { $base.Dispose() }
        }
        catch { }
    }
    if (-not $pimeRoot -and ${env:ProgramFiles(x86)}) {
        $fallback = Join-Path ${env:ProgramFiles(x86)} "PIME"
        if (Test-Path -LiteralPath $fallback) { $pimeRoot = $fallback }
    }

    $moduleRoot = $null
    if ($pimeRoot) {
        $candidate = Join-Path $pimeRoot (Join-Path "python" (Join-Path "input_methods" "fast_bopomofo"))
        if (Test-Path -LiteralPath $candidate) { $moduleRoot = $candidate }
    }

    # PIME 自帶的 Python。模組要用它跑輸入法自己的程式碼，規則才不會有第二份。
    # 解析在這裡做一次：模組各自解析時，測試就沒有辦法指定一個能跑的直譯器，
    # 只能驗「按下去不會爆」，驗不到接線本身是否真的通。
    $pythonPath = $null
    if ($pimeRoot) {
        $candidate = Join-Path $pimeRoot (Join-Path "python" (Join-Path "python3" "python.exe"))
        if (Test-Path -LiteralPath $candidate) { $pythonPath = $candidate }
    }

    [pscustomobject]@{
        StateRoot         = $stateRoot
        BackupRoot        = $backupRoot
        InstallRecordRoot = $installRecordRoot
        PimeRoot          = $pimeRoot
        ModuleRoot        = $moduleRoot
        PythonPath        = $pythonPath
        LauncherPath      = if ($pimeRoot) { Join-Path $pimeRoot "PIMELauncher.exe" } else { $null }
        CandidateUi       = Join-Path $stateRoot "candidate-ui.json"
        PhoneticFix       = Join-Path $stateRoot "phonetic-correction.json"
        Autocomplete      = Join-Path $stateRoot "autocomplete.json"
        UpdateCheck       = Join-Path $stateRoot "update-check.json"
        LogsDir           = (Get-FastBopomofoLogsDir -StateRoot $stateRoot)
        PhrasesPath       = Join-Path $stateRoot "phrases.json"
        PinsPath          = Join-Path $stateRoot "pins.json"
        RestartPime       = ${function:Restart-Pime}
        CheckUpdate       = ${function:Invoke-FastBopomofoUpdateCheck}
        UiFont            = $script:UiFont
        MonoFont          = $script:MonoFont
    }
}

function Start-FastBopomofoBackup {
    <#
        .SYNOPSIS
        開啟控制台時順手備份一次個人資料。

        永遠不要讓備份擋住控制台開啟：這裡整段包在 try/catch 裡，失敗就安靜
        跳過。控制台是「輸入法壞掉時」的求救入口，它自己一定要開得起來。

        備份工具本身在內容沒變時不會產生新檔，所以開一百次控制台不會塞出
        一百份一樣的壓縮檔。
    #>
    param(
        [string]$ModuleRoot,
        [string]$StateRoot,
        [string]$BackupRoot
    )

    try {
        if (-not $ModuleRoot) { return }
        $tool = Join-Path $ModuleRoot (Join-Path "tools" "backup_user_data.ps1")
        if (-not (Test-Path -LiteralPath $tool)) { return }
        $backupParams = @{}
        if (-not [string]::IsNullOrWhiteSpace($StateRoot)) { $backupParams.StateRoot = $StateRoot }
        if (-not [string]::IsNullOrWhiteSpace($BackupRoot)) { $backupParams.BackupRoot = $BackupRoot }
        & $tool @backupParams | Out-Null
    }
    catch { }
}

function New-FastBopomofoErrorPanel {
    param([string]$Title, [string]$Detail)

    $box = New-Object System.Windows.Forms.TextBox
    $box.Multiline = $true
    $box.ReadOnly = $true
    $box.ScrollBars = "Vertical"
    $box.Dock = "Fill"
    $box.Font = $script:MonoFont
    $box.Text = "這個模組無法載入。其餘分頁不受影響。`r`n`r`n$Title`r`n`r`n$Detail"
    $box
}

function Get-FastBopomofoModule {
    <#
        載入一個模組檔並驗證它符合合約。回傳 Name/Order/Build，
        或在任何一步失敗時回傳一個顯示錯誤的替代模組。
    #>
    param([string]$Path)

    $name = [IO.Path]::GetFileNameWithoutExtension($Path)
    try {
        $definition = & $Path
        if ($definition -is [array]) { $definition = $definition[-1] }
        if (-not $definition -or -not $definition.Name -or -not $definition.Build) {
            throw "模組必須輸出含有 Name 與 Build 的雜湊表。"
        }
        $order = if ($null -ne $definition.Order) { [int]$definition.Order } else { 999 }
        return [pscustomobject]@{
            Name  = [string]$definition.Name
            Order = $order
            Build = $definition.Build
        }
    }
    catch {
        # 控制項先做好再包進閉包。GetNewClosure 只帶走「當下這一層的變數」，
        # 帶不走 script 作用域的函式，所以閉包裡呼叫 New-FastBopomofoErrorPanel
        # 會在建構分頁時才失敗 —— 那正是這個 fallback 要避免的事。
        $panel = New-FastBopomofoErrorPanel -Title "檔案：$Path" -Detail ($_ | Out-String)
        return [pscustomobject]@{
            Name  = "$name（載入失敗）"
            Order = 999
            Build = { param($Context) $panel }.GetNewClosure()
        }
    }
}

$context = New-FastBopomofoContext

# 所有會跨事件處理程序與 GetNewClosure 閉包共用的可變狀態與工具參照。
# GetNewClosure 會建立新的動態模組作用域，閉包裡的 $script: 指向那個新模組
# 而不是本檔案，$PSScriptRoot 也會是空字串。集中放在同一個雜湊表參考型別中，
# 單實例喚起、托盤退出、背景更新檢查與資源釋放才能真正讀寫同一份狀態。
$panelState = @{
    AllowExit          = $false
    TrayHintShown      = $false
    LastUpdateUrl      = $null
    WakeEvent          = $null
    Mutex              = $null
    OwnsMutex          = $false
    UpdateRunspace     = $null
    UpdateAsync        = $null
    UpdateCheckStarted = $false
    PanelRoot          = $PSScriptRoot
    WriteLog           = ${function:Write-FastBopomofoLog}
    GetUpdateEnabled   = ${function:Get-FastBopomofoUpdateCheckEnabled}
}

# 單實例保護：避免使用者重複開啟多個控制台視窗。
# 測試模式（-NoShow）跳過互斥鎖，以免影響平行測試。
if (-not $NoShow) {
    $createdNew = $false
    try {
        $panelState.Mutex = New-Object System.Threading.Mutex($true, "Local\FastBopomofo.ControlPanel", [ref]$createdNew)
        $panelState.OwnsMutex = [bool]$createdNew
        $panelState.WakeEvent = New-Object System.Threading.EventWaitHandle(
            $false,
            [System.Threading.EventResetMode]::AutoReset,
            "Local\FastBopomofo.ControlPanel.Wake"
        )
    }
    catch {
        & $panelState.WriteLog -Component "control-panel" -Level "WARN" -Message "建立單實例同步物件失敗：$($_.Exception.Message)" -StateRoot $context.StateRoot
        $createdNew = $true
    }
    if (-not $createdNew) {
        try {
            if ($panelState.WakeEvent) { [void]$panelState.WakeEvent.Set() }
        }
        catch { }
        & $panelState.WriteLog -Component "control-panel" -Level "INFO" -Message "偵測到已有控制台實例執行中，已送出喚起訊號。" -StateRoot $context.StateRoot
        if ($panelState.WakeEvent) { try { $panelState.WakeEvent.Dispose() } catch { } }
        if ($panelState.Mutex) { try { $panelState.Mutex.Dispose() } catch { } }
        return
    }
    & $panelState.WriteLog -Component "control-panel" -Level "INFO" -Message "控制台啟動。" -StateRoot $context.StateRoot

    # 開啟控制台就順手備份一次。使用者會來開控制台，通常正是「要動設定」或
    # 「出事了」的時候——兩者都是最值得先留一份的時機。
    Start-FastBopomofoBackup -ModuleRoot $context.ModuleRoot -StateRoot $context.StateRoot -BackupRoot $context.BackupRoot
}

$form = New-Object System.Windows.Forms.Form
$form.Text = "極速注音 控制台"
$form.Font = $script:UiFont
$form.StartPosition = "CenterScreen"
$form.Size = New-Object System.Drawing.Size(940, 660)
$form.MinimumSize = New-Object System.Drawing.Size(760, 520)

$tabs = New-Object System.Windows.Forms.TabControl
$tabs.Dock = "Fill"
$tabs.Padding = New-Object System.Drawing.Point(14, 6)
$form.Controls.Add($tabs)

$moduleDirectory = Join-Path $PSScriptRoot "modules"
$loaded = @()
if (Test-Path -LiteralPath $moduleDirectory) {
    $loaded = @(
        Get-ChildItem -LiteralPath $moduleDirectory -Filter "*.ps1" -File |
            Sort-Object Name |
            ForEach-Object { Get-FastBopomofoModule -Path $_.FullName } |
            Sort-Object Order, Name
    )
}

$buildFailures = @()
foreach ($module in $loaded) {
    $page = New-Object System.Windows.Forms.TabPage
    $page.Text = $module.Name
    $page.Padding = New-Object System.Windows.Forms.Padding(12)
    $page.BackColor = [System.Drawing.SystemColors]::Window
    try {
        $control = & $module.Build $context
        if ($control) { $page.Controls.Add($control) }
        else { throw "Build 沒有回傳控制項。" }
    }
    catch {
        # 建構期的錯誤和載入期一樣，只影響這一個分頁 —— 但必須留下痕跡，
        # 否則分頁標題正常、內容卻是空的，測試與使用者都看不出哪裡壞了。
        $buildFailures += "$($module.Name): $($_.Exception.Message)"
        $page.Controls.Add((New-FastBopomofoErrorPanel `
            -Title "分頁：$($module.Name)" -Detail ($_ | Out-String)))
    }
    $tabs.TabPages.Add($page)
}

if ($tabs.TabPages.Count -eq 0) {
    $tabs.TabPages.Add((New-Object System.Windows.Forms.TabPage))
    $tabs.TabPages[0].Text = "沒有模組"
    $tabs.TabPages[0].Controls.Add((New-FastBopomofoErrorPanel `
        -Title "找不到任何模組" -Detail "預期位置：$moduleDirectory"))
}

if ($NoShow) {
    Write-Output "modules=$($loaded.Count)"
    foreach ($module in $loaded) { Write-Output "  $($module.Order)`t$($module.Name)" }
    Write-Output "buildFailures=$($buildFailures.Count)"
    foreach ($failure in $buildFailures) { Write-Output "  建構失敗 $failure" }
    $form.Dispose()
    return
}

foreach ($failure in $buildFailures) {
    & $panelState.WriteLog -Component "control-panel" -Level "ERROR" -Message "模組建構失敗：$failure" -StateRoot $context.StateRoot
}

# 系統列常駐圖示與右鍵快捷選單
$showWindow = {
    $form.Show()
    $form.ShowInTaskbar = $true
    if ($form.WindowState -eq [System.Windows.Forms.FormWindowState]::Minimized) {
        $form.WindowState = [System.Windows.Forms.FormWindowState]::Normal
    }
    $form.Activate()
}.GetNewClosure()

$trayMenu = New-Object System.Windows.Forms.ContextMenuStrip
$openItem = $trayMenu.Items.Add("開啟控制台")
$restartItem = $trayMenu.Items.Add("重啟 PIME")
[void]$trayMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
$exitItem = $trayMenu.Items.Add("結束")

$trayIcon = New-Object System.Windows.Forms.NotifyIcon
$trayIcon.Icon = [System.Drawing.SystemIcons]::Application
$trayIcon.Text = "極速注音 控制台"
$trayIcon.ContextMenuStrip = $trayMenu
$trayIcon.Visible = $true

$openItem.Add_Click($showWindow)
$trayIcon.Add_DoubleClick($showWindow)
$trayIcon.Add_BalloonTipClicked({
    $url = [string]$panelState.LastUpdateUrl
    if ($url -and ($url -match '^https?://')) {
        try { Start-Process -FilePath $url | Out-Null } catch { }
    }
}.GetNewClosure())

$restartItem.Add_Click({
    $result = & $context.RestartPime $context.LauncherPath
    $tipIcon = if ($result.Success) { [System.Windows.Forms.ToolTipIcon]::Info } else { [System.Windows.Forms.ToolTipIcon]::Warning }
    $trayIcon.ShowBalloonTip(4000, "極速注音", [string]$result.Message, $tipIcon)
}.GetNewClosure())

$exitItem.Add_Click({
    $panelState.AllowExit = $true
    $form.Close()
}.GetNewClosure())

$form.Add_FormClosing({
    param($sender, $eventArgs)
    if (-not $panelState.AllowExit -and $eventArgs.CloseReason -eq [System.Windows.Forms.CloseReason]::UserClosing) {
        $eventArgs.Cancel = $true
        $form.Hide()
        if (-not $panelState.TrayHintShown) {
            $panelState.TrayHintShown = $true
            $trayIcon.ShowBalloonTip(3000, "極速注音", "控制台已縮小至系統列，按右鍵可重啟 PIME 或結束。", [System.Windows.Forms.ToolTipIcon]::Info)
        }
    }
}.GetNewClosure())

# 監聽單實例喚起事件
$wakeTimer = New-Object System.Windows.Forms.Timer
$wakeTimer.Interval = 300
$wakeTimer.Add_Tick({
    if ($panelState.WakeEvent -and $panelState.WakeEvent.WaitOne(0)) {
        & $showWindow
    }
}.GetNewClosure())
$wakeTimer.Start()

# 啟動時於背景檢查新版本（預設開啟，可於狀態頁關閉）
$updateTimer = New-Object System.Windows.Forms.Timer
$updateTimer.Interval = 500
$updateTimer.Add_Tick({
    if ($null -ne $panelState.UpdateAsync -and $panelState.UpdateAsync.IsCompleted) {
        $updateTimer.Stop()
        $runspace = $panelState.UpdateRunspace
        $async = $panelState.UpdateAsync
        $panelState.UpdateRunspace = $null
        $panelState.UpdateAsync = $null
        try {
            $output = $runspace.EndInvoke($async)
            if ($output -and $output.Count -gt 0) {
                $updateResult = $output[-1]
                if ($updateResult -and $updateResult.HasUpdate) {
                    $panelState.LastUpdateUrl = [string]$updateResult.ReleaseUrl
                    $trayIcon.ShowBalloonTip(8000, "發現新版本 $($updateResult.LatestVersion)", "點擊此通知前往下載頁面。", [System.Windows.Forms.ToolTipIcon]::Info)
                }
            }
        }
        catch {
            & $panelState.WriteLog -Component "update-check" -Level "WARN" -Message "背景更新檢查失敗：$($_.Exception.Message)" -StateRoot $context.StateRoot
        }
        finally {
            if ($runspace) {
                try { $runspace.Dispose() } catch { }
            }
        }
    }
}.GetNewClosure())

$form.Add_Shown({
    if ($panelState.UpdateCheckStarted) { return }
    $panelState.UpdateCheckStarted = $true

    if (-not (& $panelState.GetUpdateEnabled -Path $context.UpdateCheck -Fallback $true)) {
        return
    }
    $currentVersion = "0.0.0"
    $imeCandidates = @()
    if ($context.ModuleRoot) {
        $imeCandidates += (Join-Path $context.ModuleRoot "ime.json")
    }
    if ($panelState.PanelRoot) {
        $parentRoot = Split-Path -Parent $panelState.PanelRoot
        if ($parentRoot) { $imeCandidates += (Join-Path $parentRoot "ime.json") }
    }
    foreach ($imeJsonPath in $imeCandidates) {
        if (Test-Path -LiteralPath $imeJsonPath) {
            try {
                $parsedVersion = [string](Get-Content -LiteralPath $imeJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json).version
                if ($parsedVersion) {
                    $currentVersion = $parsedVersion
                    break
                }
            }
            catch { }
        }
    }
    $runspace = $null
    try {
        $updateScriptPath = Join-Path $panelState.PanelRoot "update_check.ps1"
        $loggingScriptPath = Join-Path $panelState.PanelRoot "logging.ps1"
        $runspace = [powershell]::Create()
        [void]$runspace.AddScript({
            param($logScript, $updScript, $ver, $stateRoot)
            . $logScript
            . $updScript
            Invoke-FastBopomofoUpdateCheck -CurrentVersion $ver -StateRoot $stateRoot
        }).AddArgument($loggingScriptPath).AddArgument($updateScriptPath).AddArgument($currentVersion).AddArgument($context.StateRoot)
        $panelState.UpdateRunspace = $runspace
        $panelState.UpdateAsync = $runspace.BeginInvoke()
        $updateTimer.Start()
    }
    catch {
        if ($runspace) {
            try { $runspace.Dispose() } catch { }
        }
        $panelState.UpdateRunspace = $null
        $panelState.UpdateAsync = $null
        & $panelState.WriteLog -Component "update-check" -Level "WARN" -Message "無法啟動背景更新檢查：$($_.Exception.Message)" -StateRoot $context.StateRoot
    }
}.GetNewClosure())

try {
    [void][System.Windows.Forms.Application]::Run($form)
}
finally {
    & $panelState.WriteLog -Component "control-panel" -Level "INFO" -Message "控制台已結束。" -StateRoot $context.StateRoot
    try { $wakeTimer.Stop(); $wakeTimer.Dispose() } catch { }
    try { $updateTimer.Stop(); $updateTimer.Dispose() } catch { }
    if ($panelState.UpdateRunspace) {
        try { $panelState.UpdateRunspace.Stop() } catch { }
        try { $panelState.UpdateRunspace.Dispose() } catch { }
        $panelState.UpdateRunspace = $null
        $panelState.UpdateAsync = $null
    }
    try { $trayIcon.Visible = $false; $trayIcon.Dispose() } catch { }
    try { $trayMenu.Dispose() } catch { }
    $form.Dispose()
    if ($panelState.WakeEvent) { try { $panelState.WakeEvent.Dispose() } catch { } }
    if ($panelState.Mutex) {
        if ($panelState.OwnsMutex) {
            try { $panelState.Mutex.ReleaseMutex() } catch { }
        }
        try { $panelState.Mutex.Dispose() } catch { }
    }
}
