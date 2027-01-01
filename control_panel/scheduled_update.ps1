# 極速注音 背景更新檢查排程進入點
#
# 支援兩種觸發模式：
#   - Logon：開機登入後檢查一次（同一開機週期重複登入會去重）
#   - Daily：每天 12:00 檢查一次（休眠錯過後由工作排程器補跑，同日去重）
#
# 獨立於控制台主視窗執行：從 PanelRoot 上層 ime.json 讀取目前版本，
# 沿用 logging.ps1 與 update_check.ps1，並於獨立 runspace 中實施逾時隔離。
# 通知連結一律強制使用官方固定的 FastBopomofo Releases 網址。
[CmdletBinding()]
param(
    [ValidateSet("Logon", "Daily")]
    [string]$Trigger = "Daily",
    [string]$PanelRoot = $PSScriptRoot,
    [string]$StateRoot,
    [int]$TimeoutSec = 10,
    [int]$NetworkTimeoutSec = 5,
    [datetime]$Now = (Get-Date),
    [string]$BootId,
    [scriptblock]$CheckHandler,
    [scriptblock]$Notifier,
    [switch]$NoNotify
)

$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($PanelRoot)) {
    $PanelRoot = $PSScriptRoot
}
$resolvedPanelRoot = [System.IO.Path]::GetFullPath($PanelRoot)
if ([string]::IsNullOrWhiteSpace($StateRoot)) {
    $StateRoot = Join-Path $env:APPDATA "FastBopomofo"
}
$resolvedStateRoot = [System.IO.Path]::GetFullPath($StateRoot)

$loggingScriptPath = Join-Path $resolvedPanelRoot "logging.ps1"
if (-not (Test-Path -LiteralPath $loggingScriptPath) -and $PSScriptRoot) {
    $loggingScriptPath = Join-Path $PSScriptRoot "logging.ps1"
}
$updateCheckScriptPath = Join-Path $resolvedPanelRoot "update_check.ps1"
if (-not (Test-Path -LiteralPath $updateCheckScriptPath) -and $PSScriptRoot) {
    $updateCheckScriptPath = Join-Path $PSScriptRoot "update_check.ps1"
}

if (Test-Path -LiteralPath $loggingScriptPath) {
    . $loggingScriptPath
}
if (-not (Test-Path -LiteralPath $updateCheckScriptPath)) {
    throw "找不到 update_check.ps1：$updateCheckScriptPath"
}
. $updateCheckScriptPath

function Write-FastScheduleLog {
    param(
        [string]$Message,
        [ValidateSet("INFO", "WARN", "ERROR")]
        [string]$Level = "INFO",
        [string]$LogStateRoot
    )
    if (Get-Command Write-FastBopomofoLog -ErrorAction SilentlyContinue) {
        Write-FastBopomofoLog -Component "scheduled-update" -Level $Level -Message $Message -StateRoot $LogStateRoot
    }
}

function Get-FastUpdateMutexName {
    param([string]$TargetStateRoot)
    $normalized = $TargetStateRoot.TrimEnd('\', '/').ToLowerInvariant()
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($normalized)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hashBytes = $sha.ComputeHash($bytes)
        $hex = [System.BitConverter]::ToString($hashBytes).Replace("-", "").Substring(0, 12)
        return "Local\FastBopomofo.ScheduledUpdate.$hex"
    }
    finally {
        $sha.Dispose()
    }
}

function Get-FastUpdateBootId {
    param([datetime]$FallbackNow = (Get-Date))
    try {
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
        if ($os -and $os.LastBootUpTime) {
            return ([datetime]$os.LastBootUpTime).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
        }
    }
    catch { }
    try {
        $wmi = Get-WmiObject -Class Win32_OperatingSystem -ErrorAction Stop
        if ($wmi -and $wmi.LastBootUpTime) {
            $bootDt = [System.Management.ManagementDateTimeConverter]::ToDateTime([string]$wmi.LastBootUpTime)
            return $bootDt.ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
        }
    }
    catch { }
    return "date:" + $FallbackNow.ToString("yyyy-MM-dd")
}

function Get-FastInstalledVersion {
    param(
        [string]$TargetPanelRoot,
        [string]$LogStateRoot
    )
    $installRoot = Split-Path -Parent $TargetPanelRoot
    if ([string]::IsNullOrWhiteSpace($installRoot)) {
        Write-FastScheduleLog -Level "WARN" -Message "無法取得 PanelRoot 上層目錄，版本退回 0.0.0。" -LogStateRoot $LogStateRoot
        return "0.0.0"
    }
    $imeJsonPath = Join-Path $installRoot "ime.json"
    if (-not (Test-Path -LiteralPath $imeJsonPath)) {
        Write-FastScheduleLog -Level "WARN" -Message "找不到 ime.json（$imeJsonPath），版本退回 0.0.0。" -LogStateRoot $LogStateRoot
        return "0.0.0"
    }
    try {
        $parsed = [System.IO.File]::ReadAllText($imeJsonPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($parsed -and -not [string]::IsNullOrWhiteSpace([string]$parsed.version)) {
            return ([string]$parsed.version).Trim()
        }
        Write-FastScheduleLog -Level "WARN" -Message "ime.json 缺少 version 欄位，版本退回 0.0.0。" -LogStateRoot $LogStateRoot
        return "0.0.0"
    }
    catch {
        Write-FastScheduleLog -Level "WARN" -Message "解析 ime.json 失敗：$($_.Exception.Message)，版本退回 0.0.0。" -LogStateRoot $LogStateRoot
        return "0.0.0"
    }
}

function Read-FastScheduleState {
    param(
        [string]$Path,
        [string]$LogStateRoot
    )
    $empty = @{
        version             = 1
        lastLogonBootId     = $null
        lastLogonCheckedAt  = $null
        lastDailyDate       = $null
        lastDailyCheckedAt  = $null
        lastNotifiedVersion = $null
        lastNotifiedDate    = $null
    }
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path)) {
        return $empty
    }
    try {
        $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($null -eq $raw) { return $empty }
        return @{
            version             = 1
            lastLogonBootId     = if ($null -ne $raw.lastLogonBootId) { [string]$raw.lastLogonBootId } else { $null }
            lastLogonCheckedAt  = if ($null -ne $raw.lastLogonCheckedAt) { [string]$raw.lastLogonCheckedAt } else { $null }
            lastDailyDate       = if ($null -ne $raw.lastDailyDate) { [string]$raw.lastDailyDate } else { $null }
            lastDailyCheckedAt  = if ($null -ne $raw.lastDailyCheckedAt) { [string]$raw.lastDailyCheckedAt } else { $null }
            lastNotifiedVersion = if ($null -ne $raw.lastNotifiedVersion) { [string]$raw.lastNotifiedVersion } else { $null }
            lastNotifiedDate    = if ($null -ne $raw.lastNotifiedDate) { [string]$raw.lastNotifiedDate } else { $null }
        }
    }
    catch {
        Write-FastScheduleLog -Level "WARN" -Message "排程狀態檔損毀，重新建立：$($_.Exception.Message)" -LogStateRoot $LogStateRoot
        return $empty
    }
}

function Write-FastScheduleState {
    param(
        [string]$Path,
        [hashtable]$State
    )
    $parent = Split-Path -Parent $Path
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $tempPath = $Path + "." + [Guid]::NewGuid().ToString("N") + ".tmp"
    $payload = $State | ConvertTo-Json -Depth 4
    $encoding = New-Object System.Text.UTF8Encoding($false)
    try {
        [System.IO.File]::WriteAllText($tempPath, $payload, $encoding)
        Move-Item -LiteralPath $tempPath -Destination $Path -Force
    }
    finally {
        if (Test-Path -LiteralPath $tempPath) {
            Remove-Item -LiteralPath $tempPath -Force -ErrorAction Ignore
        }
    }
}

function Invoke-FastIsolatedScript {
    param(
        [scriptblock]$ScriptBlock,
        [object[]]$ArgumentList = @(),
        [int]$WaitTimeoutSec = 10
    )
    if ($WaitTimeoutSec -lt 1) { $WaitTimeoutSec = 1 }
    $ps = $null
    $async = $null
    $completed = $false
    try {
        $ps = [powershell]::Create()
        [void]$ps.AddScript($ScriptBlock.ToString())
        foreach ($item in $ArgumentList) {
            [void]$ps.AddArgument($item)
        }
        $async = $ps.BeginInvoke()
        $completed = $async.AsyncWaitHandle.WaitOne([TimeSpan]::FromSeconds($WaitTimeoutSec))
        if (-not $completed) {
            # 使用非同步 BeginStop 避免逾時清理反過來卡住主執行緒；
            # 逾時情境不呼叫阻塞的 Dispose，交由程序結束回收。
            try { [void]$ps.BeginStop($null, $null) } catch { }
            return @{
                Completed = $false
                TimedOut  = $true
                Output    = $null
                Error     = "排程更新檢查超過 $WaitTimeoutSec 秒，已中止本次執行。"
            }
        }
        $output = $ps.EndInvoke($async)
        $errMsg = $null
        if ($ps.HadErrors -and $ps.Streams.Error.Count -gt 0) {
            $errMsg = [string]$ps.Streams.Error[0].Exception.Message
        }
        return @{
            Completed = $true
            TimedOut  = $false
            Output    = $output
            Error     = $errMsg
        }
    }
    catch {
        return @{
            Completed = $true
            TimedOut  = $false
            Output    = $null
            Error     = $_.Exception.Message
        }
    }
    finally {
        if ($completed -and $ps) {
            try { $ps.Dispose() } catch { }
        }
    }
}

function Show-FastBopomofoUpdateNotification {
    param(
        [string]$Title,
        [string]$Message
    )
    # 無論外部傳入何值，通知目標一律鎖定為官方固定 Releases 網址。
    $safeUrl = Get-FastBopomofoReleasesUrl
    $xmlTitle = [System.Security.SecurityElement]::Escape($Title)
    $xmlMessage = [System.Security.SecurityElement]::Escape($Message)
    $xmlUrl = [System.Security.SecurityElement]::Escape($safeUrl)
    try {
        [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
        [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] | Out-Null
        $toastXml = @"
<toast activationType="protocol" launch="$xmlUrl">
  <visual>
    <binding template="ToastGeneric">
      <text>$xmlTitle</text>
      <text>$xmlMessage</text>
    </binding>
  </visual>
</toast>
"@
        $doc = New-Object Windows.Data.Xml.Dom.XmlDocument
        $doc.LoadXml($toastXml)
        $toast = [Windows.UI.Notifications.ToastNotification]::new($doc)
        $appId = "{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe"
        $toastNotifier = [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($appId)
        $toastNotifier.Show($toast)
        return $true
    }
    catch {
        # WinRT Toast 不可用時改以暫時性 NotifyIcon 氣球通知作為後備。
        $notifyIcon = $null
        $appIcon = $null
        try {
            Add-Type -AssemblyName System.Windows.Forms
            Add-Type -AssemblyName System.Drawing
            $notifyIcon = New-Object System.Windows.Forms.NotifyIcon
            try {
                $appIcon = [System.Drawing.Icon]::new((Join-Path $resolvedPanelRoot '../icon.ico'), 16, 16)
                $notifyIcon.Icon = $appIcon
            } catch {
                $notifyIcon.Icon = [System.Drawing.SystemIcons]::Information
            }
            $notifyIcon.Text = "極速注音"
            $notifyIcon.Visible = $true
            $clickState = @{ Url = $safeUrl; Clicked = $false }
            $notifyIcon.Add_BalloonTipClicked({
                $clickState.Clicked = $true
                try { Start-Process -FilePath $clickState.Url | Out-Null } catch { }
            }.GetNewClosure())
            $notifyIcon.ShowBalloonTip(8000, $Title, $Message, [System.Windows.Forms.ToolTipIcon]::Info)
            $deadline = (Get-Date).AddSeconds(9)
            while ((Get-Date) -lt $deadline -and -not $clickState.Clicked) {
                [System.Windows.Forms.Application]::DoEvents()
                Start-Sleep -Milliseconds 100
            }
            return $true
        }
        catch {
            return $false
        }
        finally {
            if ($notifyIcon) {
                try { $notifyIcon.Visible = $false; $notifyIcon.Dispose() } catch { }
            }
            if ($appIcon) { $appIcon.Dispose() }
        }
    }
}

$releasesUrl = Get-FastBopomofoReleasesUrl
$prefPath = Join-Path $resolvedStateRoot "update-check.json"
$statePath = Join-Path $resolvedStateRoot "update-schedule-state.json"
$mutex = $null
$ownsMutex = $false

try {
    if ($TimeoutSec -lt 1) { $TimeoutSec = 1 }
    if ($NetworkTimeoutSec -lt 1) { $NetworkTimeoutSec = 1 }
    $effectiveNetTimeout = [Math]::Min($NetworkTimeoutSec, $TimeoutSec)

    $mutexName = Get-FastUpdateMutexName -TargetStateRoot $resolvedStateRoot
    $createdNew = $false
    try {
        $mutex = New-Object System.Threading.Mutex($false, $mutexName, [ref]$createdNew)
        $ownsMutex = $mutex.WaitOne(0)
    }
    catch [System.Threading.AbandonedMutexException] {
        $ownsMutex = $true
    }
    catch {
        Write-FastScheduleLog -Level "WARN" -Message "建立排程互斥鎖失敗：$($_.Exception.Message)" -LogStateRoot $resolvedStateRoot
        $ownsMutex = $true
    }

    if (-not $ownsMutex) {
        Write-FastScheduleLog -Level "INFO" -Message "已有另一個更新排程正在執行，略過本次（$Trigger）。" -LogStateRoot $resolvedStateRoot
        return @{
            Status     = "Skipped"
            Reason     = "already-running"
            Trigger    = $Trigger
            Checked    = $false
            TimedOut   = $false
            HasUpdate  = $false
            Notified   = $false
            ReleaseUrl = $releasesUrl
        }
    }

    # 明確關閉時完全不連網、也不觸發任何檢查處理器。
    if (-not (Get-FastBopomofoUpdateCheckEnabled -Path $prefPath -Fallback $true)) {
        Write-FastScheduleLog -Level "INFO" -Message "自動檢查更新已關閉，略過排程檢查（$Trigger）。" -LogStateRoot $resolvedStateRoot
        return @{
            Status     = "Skipped"
            Reason     = "disabled"
            Trigger    = $Trigger
            Checked    = $false
            TimedOut   = $false
            HasUpdate  = $false
            Notified   = $false
            ReleaseUrl = $releasesUrl
        }
    }

    $state = Read-FastScheduleState -Path $statePath -LogStateRoot $resolvedStateRoot
    $effectiveBootId = $null
    $today = $Now.ToString("yyyy-MM-dd")

    if ($Trigger -eq "Logon") {
        $effectiveBootId = if (-not [string]::IsNullOrWhiteSpace($BootId)) {
            $BootId.Trim()
        }
        else {
            Get-FastUpdateBootId -FallbackNow $Now
        }
        if (-not [string]::IsNullOrWhiteSpace($state.lastLogonBootId) -and $state.lastLogonBootId -eq $effectiveBootId) {
            Write-FastScheduleLog -Level "INFO" -Message "本次開機已執行過登入更新檢查（$effectiveBootId），略過重複檢查。" -LogStateRoot $resolvedStateRoot
            return @{
                Status     = "Skipped"
                Reason     = "already-checked-this-boot"
                Trigger    = $Trigger
                BootId     = $effectiveBootId
                Checked    = $false
                TimedOut   = $false
                HasUpdate  = $false
                Notified   = $false
                ReleaseUrl = $releasesUrl
            }
        }
    }
    elseif ($Trigger -eq "Daily") {
        if (-not [string]::IsNullOrWhiteSpace($state.lastDailyDate) -and $state.lastDailyDate -eq $today) {
            Write-FastScheduleLog -Level "INFO" -Message "今日已完成每日更新檢查（$today），略過重複檢查。" -LogStateRoot $resolvedStateRoot
            return @{
                Status     = "Skipped"
                Reason     = "already-checked-today"
                Trigger    = $Trigger
                Date       = $today
                Checked    = $false
                TimedOut   = $false
                HasUpdate  = $false
                Notified   = $false
                ReleaseUrl = $releasesUrl
            }
        }
    }

    $currentVersion = Get-FastInstalledVersion -TargetPanelRoot $resolvedPanelRoot -LogStateRoot $resolvedStateRoot

    $isolatedResult = $null
    if ($null -ne $CheckHandler) {
        $isolatedResult = Invoke-FastIsolatedScript -ScriptBlock $CheckHandler `
            -ArgumentList @($currentVersion, $effectiveNetTimeout, $resolvedStateRoot, $prefPath) `
            -WaitTimeoutSec $TimeoutSec
    }
    else {
        $worker = {
            param($logPath, $updPath, $ver, $netTimeout, $stateRootPath, $prefFilePath)
            if (Test-Path -LiteralPath $logPath) { . $logPath }
            . $updPath
            Invoke-FastBopomofoUpdateCheck `
                -CurrentVersion $ver `
                -TimeoutSec $netTimeout `
                -StateRoot $stateRootPath `
                -PreferencePath $prefFilePath `
                -SkipWhenDisabled
        }
        $isolatedResult = Invoke-FastIsolatedScript -ScriptBlock $worker `
            -ArgumentList @($loggingScriptPath, $updateCheckScriptPath, $currentVersion, $effectiveNetTimeout, $resolvedStateRoot, $prefPath) `
            -WaitTimeoutSec $TimeoutSec
    }

    if ($isolatedResult.TimedOut) {
        Write-FastScheduleLog -Level "WARN" -Message "排程更新檢查逾時（$Trigger，上限 $TimeoutSec 秒），已隔離中止。" -LogStateRoot $resolvedStateRoot
        return @{
            Status         = "Timeout"
            Reason         = "timeout"
            Trigger        = $Trigger
            CurrentVersion = $currentVersion
            Checked        = $true
            TimedOut       = $true
            HasUpdate      = $false
            Notified       = $false
            ReleaseUrl     = $releasesUrl
            Message        = [string]$isolatedResult.Error
        }
    }

    $checkOutput = $null
    if ($isolatedResult.Output -and $isolatedResult.Output.Count -gt 0) {
        $checkOutput = $isolatedResult.Output[-1]
    }
    if (-not $checkOutput -or (-not [string]::IsNullOrWhiteSpace($isolatedResult.Error) -and -not $checkOutput.Ok)) {
        $errDetail = if ($isolatedResult.Error) { $isolatedResult.Error } else { "未收到有效的更新檢查結果。" }
        Write-FastScheduleLog -Level "WARN" -Message "排程更新檢查失敗（$Trigger）：$errDetail" -LogStateRoot $resolvedStateRoot
        return @{
            Status         = "Error"
            Reason         = "check-failed"
            Trigger        = $Trigger
            CurrentVersion = $currentVersion
            Checked        = $true
            TimedOut       = $false
            HasUpdate      = $false
            Notified       = $false
            ReleaseUrl     = $releasesUrl
            Message        = $errDetail
        }
    }

    if ($checkOutput.Skipped) {
        return @{
            Status         = "Skipped"
            Reason         = if ($checkOutput.Reason) { [string]$checkOutput.Reason } else { "disabled" }
            Trigger        = $Trigger
            CurrentVersion = $currentVersion
            Checked        = $false
            TimedOut       = $false
            HasUpdate      = $false
            Notified       = $false
            ReleaseUrl     = $releasesUrl
            Message        = [string]$checkOutput.Message
        }
    }

    if (-not $checkOutput.Ok) {
        Write-FastScheduleLog -Level "WARN" -Message "排程更新檢查未成功（$Trigger）：$($checkOutput.Message)" -LogStateRoot $resolvedStateRoot
        return @{
            Status         = "Error"
            Reason         = if ($checkOutput.Reason) { [string]$checkOutput.Reason } else { "check-failed" }
            Trigger        = $Trigger
            CurrentVersion = $currentVersion
            Checked        = $true
            TimedOut       = [bool]$checkOutput.TimedOut
            HasUpdate      = $false
            Notified       = $false
            ReleaseUrl     = $releasesUrl
            Message        = [string]$checkOutput.Message
        }
    }

    if ($Trigger -eq "Logon") {
        $state.lastLogonBootId = $effectiveBootId
        $state.lastLogonCheckedAt = $Now.ToString("o")
    }
    elseif ($Trigger -eq "Daily") {
        $state.lastDailyDate = $today
        $state.lastDailyCheckedAt = $Now.ToString("o")
    }

    $hasUpdate = [bool]$checkOutput.HasUpdate
    $latestVersion = [string]$checkOutput.LatestVersion
    $notified = $false

    if ($hasUpdate) {
        $title = "極速注音有新版本 $latestVersion"
        $body = "目前版本 $currentVersion，點擊通知前往官方 Releases 頁面下載。"
        if (-not $NoNotify) {
            if ($null -ne $Notifier) {
                $notified = [bool](& $Notifier $title $body $releasesUrl)
            }
            else {
                $notified = [bool](Show-FastBopomofoUpdateNotification -Title $title -Message $body)
            }
        }
        $state.lastNotifiedVersion = $latestVersion
        $state.lastNotifiedDate = $today
    }

    Write-FastScheduleState -Path $statePath -State $state
    Write-FastScheduleLog -Level "INFO" -Message "排程更新檢查完成（$Trigger，版本 $currentVersion，有更新：$hasUpdate，已通知：$notified）。" -LogStateRoot $resolvedStateRoot

    return @{
        Status         = "Checked"
        Reason         = $null
        Trigger        = $Trigger
        BootId         = $effectiveBootId
        Date           = $today
        CurrentVersion = $currentVersion
        LatestVersion  = $latestVersion
        Checked        = $true
        TimedOut       = $false
        Ok             = $true
        HasUpdate      = $hasUpdate
        Notified       = $notified
        ReleaseUrl     = $releasesUrl
        Message        = [string]$checkOutput.Message
    }
}
catch {
    Write-FastScheduleLog -Level "ERROR" -Message "排程更新執行發生未預期錯誤：$($_.Exception.Message)" -LogStateRoot $resolvedStateRoot
    return @{
        Status     = "Error"
        Reason     = "unexpected-error"
        Trigger    = $Trigger
        Checked    = $false
        TimedOut   = $false
        HasUpdate  = $false
        Notified   = $false
        ReleaseUrl = $releasesUrl
        Message    = $_.Exception.Message
    }
}
finally {
    if ($mutex) {
        if ($ownsMutex) {
            try { $mutex.ReleaseMutex() } catch { }
        }
        try { $mutex.Dispose() } catch { }
    }
}
