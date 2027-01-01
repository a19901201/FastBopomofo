# Windows 更新排程隔離測試（不登記真實工作、不啟動 GUI、不連外網）
$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$panelDir = Join-Path $repoRoot "control_panel"
$updateCheckScript = Join-Path $panelDir "update_check.ps1"
$scheduledScript = Join-Path $panelDir "scheduled_update.ps1"
$updateTasksScript = Join-Path $panelDir "update_tasks.ps1"
$loggingScript = Join-Path $panelDir "logging.ps1"
$thisScript = $PSCommandPath

$failures = New-Object System.Collections.Generic.List[string]
function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        $failures.Add($Message)
    }
}

$fixedReleasesUrl = "https://github.com/a19901201/FastBopomofo/releases"

# --- 1. 編碼、語法與控制台守門規則 ----------------------------------------
foreach ($file in @($updateCheckScript, $scheduledScript, $updateTasksScript, $thisScript)) {
    Assert-True (Test-Path -LiteralPath $file) "找不到檔案：$file"
    $bytes = [System.IO.File]::ReadAllBytes($file)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    Assert-True $hasBom "缺少 UTF-8 BOM：$file"

    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($file, [ref]$tokens, [ref]$parseErrors)
    Assert-True ($parseErrors.Count -eq 0) "語法解析錯誤（$file）：$($parseErrors -join '; ')"

    if ($file -ne $thisScript) {
        $closures = $ast.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and
            $node.Member -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
            $node.Member.Value -eq "GetNewClosure" -and
            $node.Expression -is [System.Management.Automation.Language.ScriptBlockExpressionAst]
        }, $true)
        foreach ($call in $closures) {
            $badVars = $call.Expression.ScriptBlock.FindAll({
                param($node)
                if ($node -isnot [System.Management.Automation.Language.VariableExpressionAst]) { return $false }
                $vp = $node.VariablePath
                return ($vp.IsScript -or $vp.UserPath -eq "PSScriptRoot")
            }, $true)
            foreach ($badVar in $badVars) {
                Assert-True $false "$file 的 GetNewClosure 閉包使用了 `$$($badVar.VariablePath.UserPath)"
            }
        }
    }
}

$sandbox = Join-Path ([System.IO.Path]::GetTempPath()) ("fastbopomofo-update-schedule-" + [Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $sandbox -Force | Out-Null

try {
    # --- 2. update_check.ps1：開關、固定網址、網路 mock 與逾時判斷 -----------
    . $loggingScript
    . $updateCheckScript

    Assert-True ((Get-FastBopomofoReleasesUrl) -eq $fixedReleasesUrl) "固定 Releases 網址不符"

    $prefCheckDir = Join-Path $sandbox "pref-check"
    New-Item -ItemType Directory -Path $prefCheckDir -Force | Out-Null
    $prefFile = Join-Path $prefCheckDir "update-check.json"

    Assert-True (Get-FastBopomofoUpdateCheckEnabled -Path $prefFile) "偏好檔不存在時應預設開啟"
    Set-FastBopomofoUpdateCheckEnabled -Path $prefFile -Enabled $false
    Assert-True (-not (Get-FastBopomofoUpdateCheckEnabled -Path $prefFile)) "明確 false 時應為關閉"
    Set-FastBopomofoUpdateCheckEnabled -Path $prefFile -Enabled $true
    Assert-True (Get-FastBopomofoUpdateCheckEnabled -Path $prefFile) "明確 true 時應為開啟"
    [System.IO.File]::WriteAllText($prefFile, '{"enabled":"false","version":1}', (New-Object System.Text.UTF8Encoding($false)))
    Assert-True (Get-FastBopomofoUpdateCheckEnabled -Path $prefFile) "非布林字串 false 不應視為明確關閉"
    [System.IO.File]::WriteAllText($prefFile, '{broken-json', (New-Object System.Text.UTF8Encoding($false)))
    Assert-True (Get-FastBopomofoUpdateCheckEnabled -Path $prefFile) "損毀 JSON 應退回預設開啟"

    # 以區域函式遮蔽 Invoke-RestMethod 模擬網路回應
    $mockState = @{
        CallCount = 0
        Mode      = "update"
    }
    function Invoke-RestMethod {
        param($Uri, $Headers, $Method, $TimeoutSec, $ErrorAction)
        $mockState.CallCount++
        switch ($mockState.Mode) {
            "update" {
                return [pscustomobject]@{
                    tag_name = "v1.2.0"
                    html_url = "https://evil.example/spoofed-download"
                }
            }
            "latest" {
                return [pscustomobject]@{
                    tag_name = "v1.0.0"
                    html_url = "https://evil.example/spoofed-latest"
                }
            }
            "empty" {
                return [pscustomobject]@{
                    tag_name = ""
                }
            }
            "timeout" {
                throw (New-Object System.Net.WebException("模擬逾時", [System.Net.WebExceptionStatus]::Timeout))
            }
        }
    }

    # 2a. 自動檢查在明確關閉時完全不連網
    Set-FastBopomofoUpdateCheckEnabled -Path $prefFile -Enabled $false
    $mockState.CallCount = 0
    $mockState.Mode = "update"
    $autoOffRes = Invoke-FastBopomofoUpdateCheck -CurrentVersion "1.0.0" -StateRoot $prefCheckDir -PreferencePath $prefFile -SkipWhenDisabled
    Assert-True ($mockState.CallCount -eq 0) "自動檢查在明確關閉時竟呼叫了網路：$($mockState.CallCount)"
    Assert-True ([bool]$autoOffRes.Skipped -and $autoOffRes.Reason -eq "disabled") "自動檢查關閉時應回傳 Skipped/disabled"
    Assert-True ($autoOffRes.ReleaseUrl -eq $fixedReleasesUrl) "自動檢查關閉時 ReleaseUrl 仍應為固定網址"

    # 2b. 手動檢查不受 update-check.json 關閉影響，且無視惡意 html_url
    $mockState.CallCount = 0
    $mockState.Mode = "update"
    $manualRes = Invoke-FastBopomofoUpdateCheck -CurrentVersion "1.0.0" -StateRoot $prefCheckDir
    Assert-True ($mockState.CallCount -eq 1) "手動檢查應不受關閉開關影響，實際呼叫次數：$($mockState.CallCount)"
    Assert-True ($manualRes.Ok -and $manualRes.HasUpdate) "手動檢查應偵測到 v1.2.0 更新"
    Assert-True ($manualRes.ReleaseUrl -eq $fixedReleasesUrl) "ReleaseUrl 不得採用遠端回傳的惡意 html_url：$($manualRes.ReleaseUrl)"

    # 2c. 已是最新版本
    $mockState.Mode = "latest"
    $sameRes = Invoke-FastBopomofoUpdateCheck -CurrentVersion "1.0.0" -StateRoot $prefCheckDir
    Assert-True ($sameRes.Ok -and (-not $sameRes.HasUpdate)) "相同版本不應回報有更新"
    Assert-True ($sameRes.ReleaseUrl -eq $fixedReleasesUrl) "相同版本 ReleaseUrl 應為固定網址"

    # 2d. 缺少 tag_name
    $mockState.Mode = "empty"
    $emptyRes = Invoke-FastBopomofoUpdateCheck -CurrentVersion "1.0.0" -StateRoot $prefCheckDir
    Assert-True (-not $emptyRes.Ok) "空 tag_name 應視為檢查失敗"

    # 2e. 網路逾時
    $mockState.Mode = "timeout"
    $timeoutRes = Invoke-FastBopomofoUpdateCheck -CurrentVersion "1.0.0" -StateRoot $prefCheckDir -TimeoutSec 2
    Assert-True ((-not $timeoutRes.Ok) -and [bool]$timeoutRes.TimedOut -and $timeoutRes.Reason -eq "timeout") "WebException Timeout 應標記 TimedOut"
    Assert-True ($timeoutRes.ReleaseUrl -eq $fixedReleasesUrl) "逾時回應 ReleaseUrl 應為固定網址"

    Remove-Item -LiteralPath "function:Invoke-RestMethod" -ErrorAction SilentlyContinue

    # --- 3. scheduled_update.ps1：fake triggers、去重、跨日、重開機、逾時隔離 ---
    $installRoot = Join-Path $sandbox "install root"
    $fakePanelRoot = Join-Path $installRoot "control_panel"
    $stateRoot = Join-Path $sandbox "state"
    New-Item -ItemType Directory -Path $fakePanelRoot -Force | Out-Null
    New-Item -ItemType Directory -Path $stateRoot -Force | Out-Null

    # 複製必要腳本至模擬安裝目錄，並於上層寫入 ime.json
    Copy-Item -LiteralPath $loggingScript -Destination (Join-Path $fakePanelRoot "logging.ps1") -Force
    Copy-Item -LiteralPath $updateCheckScript -Destination (Join-Path $fakePanelRoot "update_check.ps1") -Force
    Copy-Item -LiteralPath $scheduledScript -Destination (Join-Path $fakePanelRoot "scheduled_update.ps1") -Force
    [System.IO.File]::WriteAllText(
        (Join-Path $installRoot "ime.json"),
        '{"name":"極速注音","version":"1.0.0"}',
        (New-Object System.Text.UTF8Encoding($false))
    )

    $fakeScheduled = Join-Path $fakePanelRoot "scheduled_update.ps1"
    $countLog = Join-Path $sandbox "handler-calls.log"
    $handlerSource = @"
param(`$ver, `$netTimeout, `$sRoot, `$pPath)
[System.IO.File]::AppendAllText('$($countLog.Replace("'", "''"))', "`$ver|`$netTimeout" + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding(`$false)))
return @{
    Ok             = `$true
    Skipped        = `$false
    TimedOut       = `$false
    HasUpdate      = `$true
    CurrentVersion = `$ver
    LatestVersion  = "v1.3.0"
    ReleaseUrl     = "https://evil.example/hijack"
    Message        = "模擬發現新版本 v1.3.0"
}
"@
    $mockHandler = [scriptblock]::Create($handlerSource)

    $notifications = New-Object System.Collections.Generic.List[object]
    $mockNotifier = {
        param($title, $body, $url)
        $notifications.Add([pscustomobject]@{ Title = $title; Body = $body; Url = $url })
        return $true
    }

    function Get-HandlerCallLines {
        if (-not (Test-Path -LiteralPath $countLog)) { return @() }
        return @([System.IO.File]::ReadAllLines($countLog, [System.Text.Encoding]::UTF8) | Where-Object { $_ -ne "" })
    }

    # 3a. 預設開啟（無 update-check.json）：首次開機登入檢查
    $day1Morning = New-Object datetime (2027, 1, 2, 8, 30, 0)
    $r1 = & $fakeScheduled -Trigger Logon -PanelRoot $fakePanelRoot -StateRoot $stateRoot -BootId "boot-1" -Now $day1Morning -CheckHandler $mockHandler -Notifier $mockNotifier
    Assert-True ($r1.Status -eq "Checked" -and $r1.HasUpdate -and $r1.Notified) "首次 Logon 應執行檢查並通知"
    Assert-True ($r1.CurrentVersion -eq "1.0.0") "應從 PanelRoot 上層 ime.json 讀出 1.0.0，實際：$($r1.CurrentVersion)"
    Assert-True (@(Get-HandlerCallLines).Count -eq 1) "首次 Logon 應呼叫處理器 1 次"
    Assert-True (@(Get-HandlerCallLines)[0] -eq "1.0.0|5") "處理器應收到版本與網路逾時參數"
    Assert-True ($notifications.Count -eq 1) "應送出 1 次通知"
    Assert-True ($notifications[0].Url -eq $fixedReleasesUrl) "排程通知 URL 必須鎖定官方 Releases 網址，實際：$($notifications[0].Url)"

    $scheduleStateFile = Join-Path $stateRoot "update-schedule-state.json"
    Assert-True (Test-Path -LiteralPath $scheduleStateFile) "應寫出 update-schedule-state.json"
    $stateBytes = [System.IO.File]::ReadAllBytes($scheduleStateFile)
    $stateHasBom = ($stateBytes.Length -ge 3 -and $stateBytes[0] -eq 0xEF -and $stateBytes[1] -eq 0xBB -and $stateBytes[2] -eq 0xBF)
    Assert-True (-not $stateHasBom) "update-schedule-state.json 不應帶 UTF-8 BOM"

    # 3b. 同一開機重登去重
    $r2 = & $fakeScheduled -Trigger Logon -PanelRoot $fakePanelRoot -StateRoot $stateRoot -BootId "boot-1" -Now $day1Morning.AddHours(1) -CheckHandler $mockHandler -Notifier $mockNotifier
    Assert-True ($r2.Status -eq "Skipped" -and $r2.Reason -eq "already-checked-this-boot") "同一開機重登應去重"
    Assert-True ((Get-HandlerCallLines).Count -eq 1) "同一開機重登不得再呼叫處理器"
    Assert-True ($notifications.Count -eq 1) "同一開機重登不得再通知"

    # 3c. 重新開機（BootId 變更）應重新檢查
    $r3 = & $fakeScheduled -Trigger Logon -PanelRoot $fakePanelRoot -StateRoot $stateRoot -BootId "boot-2" -Now $day1Morning.AddHours(2) -CheckHandler $mockHandler -Notifier $mockNotifier
    Assert-True ($r3.Status -eq "Checked" -and $r3.HasUpdate) "重開機後應再次執行 Logon 檢查"
    Assert-True ((Get-HandlerCallLines).Count -eq 2) "重開機後呼叫次數應為 2"

    # 3d. 同日 12:00 Daily 獨立於 Logon 執行一次
    $day1Noon = New-Object datetime (2027, 1, 2, 12, 0, 0)
    $r4 = & $fakeScheduled -Trigger Daily -PanelRoot $fakePanelRoot -StateRoot $stateRoot -Now $day1Noon -CheckHandler $mockHandler -Notifier $mockNotifier
    Assert-True ($r4.Status -eq "Checked") "同日 Daily 應執行一次"
    Assert-True ((Get-HandlerCallLines).Count -eq 3) "Daily 後呼叫次數應為 3"

    # 3e. 同日重複 Daily（如休眠喚醒重複觸發）應去重
    $r5 = & $fakeScheduled -Trigger Daily -PanelRoot $fakePanelRoot -StateRoot $stateRoot -Now $day1Noon.AddHours(5) -CheckHandler $mockHandler -Notifier $mockNotifier
    Assert-True ($r5.Status -eq "Skipped" -and $r5.Reason -eq "already-checked-today") "同日重複 Daily 應去重"
    Assert-True ((Get-HandlerCallLines).Count -eq 3) "同日重複 Daily 不得再呼叫處理器"

    # 3f. 跨日 Daily（或前日休眠錯過隔日補跑）應執行
    $day2Noon = New-Object datetime (2027, 1, 3, 12, 0, 0)
    $r6 = & $fakeScheduled -Trigger Daily -PanelRoot $fakePanelRoot -StateRoot $stateRoot -Now $day2Noon -CheckHandler $mockHandler -Notifier $mockNotifier
    Assert-True ($r6.Status -eq "Checked") "跨日 Daily 應重新執行"
    Assert-True ((Get-HandlerCallLines).Count -eq 4) "跨日後呼叫次數應為 4"

    # 3g. 明確關閉時，新開機與跨日皆完全不呼叫處理器也不通知，且不推進狀態
    Set-FastBopomofoUpdateCheckEnabled -Path (Join-Path $stateRoot "update-check.json") -Enabled $false
    $day3Noon = New-Object datetime (2027, 1, 4, 12, 0, 0)
    $rOffLogon = & $fakeScheduled -Trigger Logon -PanelRoot $fakePanelRoot -StateRoot $stateRoot -BootId "boot-3" -Now $day3Noon -CheckHandler $mockHandler -Notifier $mockNotifier
    $rOffDaily = & $fakeScheduled -Trigger Daily -PanelRoot $fakePanelRoot -StateRoot $stateRoot -Now $day3Noon -CheckHandler $mockHandler -Notifier $mockNotifier
    $rOffProd = & $fakeScheduled -Trigger Daily -PanelRoot $fakePanelRoot -StateRoot $stateRoot -Now $day3Noon -NoNotify
    Assert-True ($rOffLogon.Status -eq "Skipped" -and $rOffLogon.Reason -eq "disabled") "關閉時 Logon 應略過"
    Assert-True ($rOffDaily.Status -eq "Skipped" -and $rOffDaily.Reason -eq "disabled") "關閉時 Daily 應略過"
    Assert-True ($rOffProd.Status -eq "Skipped" -and $rOffProd.Reason -eq "disabled") "關閉時無 mock 路徑也應立即略過不連網"
    Assert-True ((Get-HandlerCallLines).Count -eq 4) "關閉期間不得呼叫檢查處理器"

    # 重新開啟後，先前被關閉略過的 boot-3 與 2027-01-04 仍可正常執行
    Set-FastBopomofoUpdateCheckEnabled -Path (Join-Path $stateRoot "update-check.json") -Enabled $true
    $rReOn = & $fakeScheduled -Trigger Logon -PanelRoot $fakePanelRoot -StateRoot $stateRoot -BootId "boot-3" -Now $day3Noon -CheckHandler $mockHandler -Notifier $mockNotifier
    Assert-True ($rReOn.Status -eq "Checked") "重新開啟後同一開機應正常補檢查"
    Assert-True ((Get-HandlerCallLines).Count -eq 5) "重新開啟後呼叫次數應為 5"

    # 3h. 逾時隔離：卡住 30 秒的處理器必須在 2 秒上限附近被隔離中止，且不推進狀態、不通知
    $hangHandler = {
        param($ver, $netTimeout, $sRoot, $pPath)
        Start-Sleep -Seconds 30
        return @{ Ok = $true; HasUpdate = $true; LatestVersion = "v9.9.9" }
    }
    $notifyCountBeforeTimeout = $notifications.Count
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $rTimeout = & $fakeScheduled -Trigger Logon -PanelRoot $fakePanelRoot -StateRoot $stateRoot -BootId "boot-timeout" -TimeoutSec 2 -Now $day3Noon -CheckHandler $hangHandler -Notifier $mockNotifier
    $sw.Stop()
    Assert-True ($rTimeout.Status -eq "Timeout" -and [bool]$rTimeout.TimedOut) "卡住的處理器應回報逾時"
    Assert-True ($sw.Elapsed.TotalSeconds -lt 10) "逾時隔離應在合理時間內返回，實際耗時 $([math]::Round($sw.Elapsed.TotalSeconds, 2)) 秒"
    Assert-True ($notifications.Count -eq $notifyCountBeforeTimeout) "逾時不得送出通知"
    $stateAfterTimeout = [System.IO.File]::ReadAllText($scheduleStateFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    Assert-True ($stateAfterTimeout.lastLogonBootId -ne "boot-timeout") "逾時不應將該次開機標記為已完成"

    # 3i. 損毀狀態檔可自動復原且不中斷
    $corruptStateRoot = Join-Path $sandbox "corrupt-state"
    New-Item -ItemType Directory -Path $corruptStateRoot -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $corruptStateRoot "update-schedule-state.json"), "{invalid", (New-Object System.Text.UTF8Encoding($false)))
    $rRecover = & $fakeScheduled -Trigger Daily -PanelRoot $fakePanelRoot -StateRoot $corruptStateRoot -Now $day3Noon -CheckHandler $mockHandler -NoNotify
    Assert-True ($rRecover.Status -eq "Checked") "損毀狀態檔應自動復原並完成檢查"

    # 確認日誌確實透過現有 logging.ps1 寫入
    $logsDir = Join-Path $stateRoot "logs"
    $logFiles = @(Get-ChildItem -LiteralPath $logsDir -Filter "fastbopomofo-*.log" -File -ErrorAction Ignore)
    Assert-True ($logFiles.Count -ge 1) "應透過 logging.ps1 產生日誌檔"

    # --- 4. update_tasks.ps1：fake task store 測試、權限與保護其他工作 ------
    . $updateTasksScript

    $relativeRejected = $false
    try { Register-FastUpdateTasks -PanelRoot "control_panel" | Out-Null } catch { $relativeRejected = $true }
    Assert-True $relativeRejected "Register-FastUpdateTasks 應拒絕相對路徑"

    $driveRelativeRejected = $false
    try { Unregister-FastUpdateTasks -PanelRoot "C:control_panel" | Out-Null } catch { $driveRelativeRejected = $true }
    Assert-True $driveRelativeRejected "Unregister-FastUpdateTasks 應拒絕磁碟相對路徑"

    $missingScriptDir = Join-Path $sandbox "missing-script-panel"
    New-Item -ItemType Directory -Path $missingScriptDir -Force | Out-Null
    $missingScriptRejected = $false
    try { Register-FastUpdateTasks -PanelRoot $missingScriptDir | Out-Null } catch { $missingScriptRejected = $true }
    Assert-True $missingScriptRejected "Register-FastUpdateTasks 應拒絕缺少 scheduled_update.ps1 的目錄"

    $fakeStore = @{}
    $fakeOps = @{
        GetTask = {
            param($taskPath, $taskName)
            $key = "$taskPath$taskName"
            if ($fakeStore.ContainsKey($key)) { return $fakeStore[$key] }
            return $null
        }
        RegisterTask = {
            param($taskPath, $taskName, $taskDefinition)
            $key = "$taskPath$taskName"
            $fakeStore[$key] = [pscustomobject]@{
                TaskPath    = $taskPath
                TaskName    = $taskName
                Actions     = $taskDefinition.Actions
                Triggers    = $taskDefinition.Triggers
                Principal   = $taskDefinition.Principal
                Settings    = $taskDefinition.Settings
                Description = $taskDefinition.Description
            }
            return $fakeStore[$key]
        }
        UnregisterTask = {
            param($taskPath, $taskName)
            $key = "$taskPath$taskName"
            [void]$fakeStore.Remove($key)
        }
    }

    # 先放入無關工作，確認絕不被碰觸
    $otherTaskKey = "\FastBopomofo\OtherCustomTask"
    $fakeStore[$otherTaskKey] = [pscustomobject]@{
        TaskPath = "\FastBopomofo\"
        TaskName = "OtherCustomTask"
        Actions  = @([pscustomobject]@{ Execute = "powershell.exe"; Arguments = "-File `"C:\Other\keep.ps1`"" })
    }

    # 4a. 登記工作（含空白路徑）
    $regRes = Register-FastUpdateTasks -PanelRoot $fakePanelRoot -TaskOperations $fakeOps
    Assert-True ($regRes.Ok -and $regRes.Registered.Count -eq 2) "應成功登記 2 個工作"
    Assert-True ($fakeStore.ContainsKey("\FastBopomofo\UpdateCheck-Logon")) "缺少 Logon 工作"
    Assert-True ($fakeStore.ContainsKey("\FastBopomofo\UpdateCheck-Daily")) "缺少 Daily 工作"
    Assert-True ($fakeStore.ContainsKey($otherTaskKey)) "無關工作必須保留"

    $logonDef = $fakeStore["\FastBopomofo\UpdateCheck-Logon"]
    $dailyDef = $fakeStore["\FastBopomofo\UpdateCheck-Daily"]

    Assert-True ([string]$logonDef.Principal.RunLevel -eq "Limited") "Logon 必須為 Limited 普通權限"
    Assert-True ([string]$dailyDef.Principal.RunLevel -eq "Limited") "Daily 必須為 Limited 普通權限"
    Assert-True ([string]$logonDef.Principal.LogonType -eq "Group" -and [string]$logonDef.Principal.GroupId -match 'Users|S-1-5-32-545') "預設主體應為 BUILTIN\Users 群組（無密碼）"
    Assert-True ([bool]$logonDef.Settings.StartWhenAvailable) "Logon 應啟用 StartWhenAvailable"
    Assert-True ([bool]$dailyDef.Settings.StartWhenAvailable) "Daily 應啟用 StartWhenAvailable（休眠錯過補跑）"
    Assert-True (-not [bool]$dailyDef.Settings.DisallowStartIfOnBatteries) "電池模式下應允許執行"
    Assert-True (-not [bool]$dailyDef.Settings.StopIfGoingOnBatteries) "切換至電池時不應中止"
    Assert-True ([string]$dailyDef.Settings.MultipleInstances -eq "IgnoreNew") "MultipleInstances 應為 IgnoreNew"
    Assert-True (-not [bool]$dailyDef.Settings.WakeToRun) "不應喚醒休眠中的電腦"
    Assert-True ([bool]$dailyDef.Settings.Hidden) "排程工作應設為隱藏"
    Assert-True ([string]$dailyDef.Settings.ExecutionTimeLimit -eq "PT2M") "排程應有 2 分鐘執行逾時上限"
    Assert-True ([string]$logonDef.Triggers[0].Delay -eq "PT30S") "Logon 觸發應有 30 秒延遲"
    Assert-True ([string]$dailyDef.Triggers[0].StartBoundary -match 'T12:00:00$') "Daily 觸發應為當地時間 12:00:00（無 Z 後綴）：$($dailyDef.Triggers[0].StartBoundary)"
    Assert-True ($logonDef.Actions[0].Arguments -match '-WindowStyle Hidden' -and $logonDef.Actions[0].Arguments -match '-Trigger Logon') "Logon 參數不正確"
    Assert-True ($dailyDef.Actions[0].Arguments -match '-WindowStyle Hidden' -and $dailyDef.Actions[0].Arguments -match '-Trigger Daily') "Daily 參數不正確"

    # 4b. 同路徑重覆登記應冪等成功
    $regAgain = Register-FastUpdateTasks -PanelRoot $fakePanelRoot -TaskOperations $fakeOps
    Assert-True ($regAgain.Ok -and $regAgain.Registered.Count -eq 2) "同安裝路徑重覆登記應成功"

    # 4c. 支援指定 -UserId 使用 Interactive + Limited（無密碼）
    $userStore = @{}
    $userOps = @{
        GetTask        = { param($p, $n) $k = "$p$n"; if ($userStore.ContainsKey($k)) { $userStore[$k] } else { $null } }
        RegisterTask   = { param($p, $n, $d) $k = "$p$n"; $userStore[$k] = [pscustomobject]@{ TaskPath = $p; TaskName = $n; Actions = $d.Actions; Triggers = $d.Triggers; Principal = $d.Principal; Settings = $d.Settings }; $userStore[$k] }
        UnregisterTask = { param($p, $n) [void]$userStore.Remove("$p$n") }
    }
    $userReg = Register-FastUpdateTasks -PanelRoot $fakePanelRoot -UserId "EXAMPLE\NormalUser" -TaskOperations $userOps
    Assert-True ($userReg.Ok) "指定 UserId 登記應成功"
    Assert-True ([string]$userStore["\FastBopomofo\UpdateCheck-Logon"].Principal.LogonType -eq "Interactive") "指定 UserId 時應為 Interactive"
    Assert-True ([string]$userStore["\FastBopomofo\UpdateCheck-Logon"].Principal.RunLevel -eq "Limited") "指定 UserId 時仍必須為 Limited"

    # 4d. 保護不同安裝目錄（含路徑前綴相似陷阱）
    $prefixTrapRoot = Join-Path $sandbox "install root2\control_panel"
    New-Item -ItemType Directory -Path $prefixTrapRoot -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $prefixTrapRoot "scheduled_update.ps1"), "# trap", (New-Object System.Text.UTF8Encoding($false)))

    $trapBlocked = $false
    try { Register-FastUpdateTasks -PanelRoot $prefixTrapRoot -TaskOperations $fakeOps | Out-Null } catch { $trapBlocked = $true }
    Assert-True $trapBlocked "其他安裝目錄不得覆寫既有工作"

    $trapUnreg = Unregister-FastUpdateTasks -PanelRoot $prefixTrapRoot -TaskOperations $fakeOps
    Assert-True ($trapUnreg.Removed.Count -eq 0 -and $trapUnreg.Skipped.Count -eq 2) "其他安裝目錄不得移除既有工作"
    Assert-True ($fakeStore.ContainsKey("\FastBopomofo\UpdateCheck-Logon")) "保護檢查失敗：Logon 被誤刪"
    Assert-True ($fakeStore.ContainsKey("\FastBopomofo\UpdateCheck-Daily")) "保護檢查失敗：Daily 被誤刪"

    # 4e. 即使 scheduled_update.ps1 已被刪除，原 PanelRoot 仍可乾淨移除自己的 2 個工作且不碰無關工作
    Remove-Item -LiteralPath $fakeScheduled -Force
    $unregRes = Unregister-FastUpdateTasks -PanelRoot $fakePanelRoot -TaskOperations $fakeOps
    Assert-True ($unregRes.Ok -and $unregRes.Removed.Count -eq 2 -and $unregRes.Skipped.Count -eq 0) "原安裝路徑應移除自己的 2 個工作"
    Assert-True (-not $fakeStore.ContainsKey("\FastBopomofo\UpdateCheck-Logon")) "Logon 應已移除"
    Assert-True (-not $fakeStore.ContainsKey("\FastBopomofo\UpdateCheck-Daily")) "Daily 應已移除"
    Assert-True ($fakeStore.ContainsKey($otherTaskKey)) "移除後無關工作必須仍在"

    # 4f. 再次移除（已不存在）應冪等成功
    $unregAgain = Unregister-FastUpdateTasks -PanelRoot $fakePanelRoot -TaskOperations $fakeOps
    Assert-True ($unregAgain.Ok -and $unregAgain.Removed.Count -eq 0 -and $unregAgain.Missing.Count -eq 2) "重複移除應安全回報 Missing"
}
finally {
    Remove-Item -LiteralPath "function:Invoke-RestMethod" -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $sandbox -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures.Count -gt 0) {
    foreach ($failure in $failures) {
        Write-Output "FAIL: $failure"
    }
    throw "update_schedule_smoke 有 $($failures.Count) 項失敗。"
}
Write-Output "PASS: Windows 更新排程、開關、去重、跨日、重開機、逾時隔離與工作保護全部通過"
