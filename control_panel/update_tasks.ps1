# 極速注音 Windows 更新檢查工作排程管理
#
# 提供兩個供安裝/解除安裝程式（提權狀態）dot-source 呼叫的函式：
#   - Register-FastUpdateTasks -PanelRoot <absolute control_panel dir>
#   - Unregister-FastUpdateTasks -PanelRoot <same>
#
# 安全與保護原則：
#   - 僅於專屬路徑 \FastBopomofo\ 建立/管理兩個明確命名的工作：
#     UpdateCheck-Logon 與 UpdateCheck-Daily
#   - 執行身分為登入使用者普通權限（RunLevel = Limited），絕不保存密碼
#   - 預設採用 GroupId S-1-5-32-545（BUILTIN\Users，語系無關），確保任何登入
#     使用者都能在自己的工作階段以普通權限執行，且不受提權安裝帳號差異影響
#   - 覆寫或移除前嚴格驗證工作的 Execute 與 -File 路徑完全等於本安裝的
#     <PanelRoot>\scheduled_update.ps1，絕不碰觸其他安裝或其他排程工作

$script:FastUpdateTaskPath = "\FastBopomofo\"
$script:FastUpdateLogonTaskName = "UpdateCheck-Logon"
$script:FastUpdateDailyTaskName = "UpdateCheck-Daily"
$script:FastUpdateUsersGroupSid = "S-1-5-32-545"

function ConvertTo-FastNormalizedTaskPath {
    param([string]$TaskPath = $script:FastUpdateTaskPath)
    $clean = if ([string]::IsNullOrWhiteSpace($TaskPath)) { "\" } else { $TaskPath.Trim().Replace('/', '\') }
    if (-not $clean.StartsWith("\")) { $clean = "\" + $clean }
    if (-not $clean.EndsWith("\")) { $clean = $clean + "\" }
    return $clean
}

function Resolve-FastAbsolutePanelRoot {
    param([string]$PanelRoot)
    if ([string]::IsNullOrWhiteSpace($PanelRoot)) {
        throw "必須提供 PanelRoot 絕對路徑。"
    }
    $trimmed = $PanelRoot.Trim()
    # Windows 上 [Path]::IsPathRooted("C:foo") 為 true 但屬磁碟相對路徑，必須額外擋掉。
    if ($trimmed -notmatch '^([a-zA-Z]:[\\/]|\\\\[^\\]+[\\/][^\\]+)') {
        throw "PanelRoot 必須是絕對路徑：$PanelRoot"
    }
    $full = [System.IO.Path]::GetFullPath($trimmed)
    $root = [System.IO.Path]::GetPathRoot($full)
    if ($full.Length -gt $root.Length) {
        $full = $full.TrimEnd('\', '/')
    }
    return $full
}

function Get-FastUpdatePowerShellPath {
    if (-not [string]::IsNullOrWhiteSpace($env:WINDIR)) {
        $candidate = Join-Path $env:WINDIR (Join-Path "System32" (Join-Path "WindowsPowerShell" (Join-Path "v1.0" "powershell.exe")))
        if (Test-Path -LiteralPath $candidate) {
            return $candidate
        }
    }
    return "powershell.exe"
}

function Get-FastUpdateFileArgument {
    param([string]$Arguments)
    if ([string]::IsNullOrWhiteSpace($Arguments)) { return $null }
    $fileMatches = [regex]::Matches($Arguments, '(?:^|\s)-File\s+(?:"([^"]+)"|([^\s"]+))(?=\s|$)', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if ($fileMatches.Count -ne 1) { return $null }
    $m = $fileMatches[0]
    if ($m.Groups[1].Success) { return $m.Groups[1].Value }
    if ($m.Groups[2].Success) { return $m.Groups[2].Value }
    return $null
}

function Test-FastUpdateTaskOwnedByPanelRoot {
    param(
        $Task,
        [string]$PanelRoot,
        [string]$TaskPath = $script:FastUpdateTaskPath,
        [string[]]$AllowedTaskNames = @($script:FastUpdateLogonTaskName, $script:FastUpdateDailyTaskName)
    )
    if ($null -eq $Task) { return $false }

    $expectedTaskPath = ConvertTo-FastNormalizedTaskPath -TaskPath $TaskPath
    $actualTaskPath = ConvertTo-FastNormalizedTaskPath -TaskPath ([string]$Task.TaskPath)
    if (-not [string]::Equals($actualTaskPath, $expectedTaskPath, [StringComparison]::OrdinalIgnoreCase)) {
        return $false
    }

    $actualTaskName = [string]$Task.TaskName
    $nameAllowed = $false
    foreach ($candidateName in $AllowedTaskNames) {
        if ([string]::Equals($actualTaskName, $candidateName, [StringComparison]::OrdinalIgnoreCase)) {
            $nameAllowed = $true
            break
        }
    }
    if (-not $nameAllowed) { return $false }

    $actions = @($Task.Actions)
    if ($actions.Count -ne 1) { return $false }
    $action = $actions[0]
    if ($null -eq $action) { return $false }

    $execPath = [string]$action.Execute
    if ([string]::IsNullOrWhiteSpace($execPath)) { return $false }
    $execName = [System.IO.Path]::GetFileName($execPath)
    if (-not [string]::Equals($execName, "powershell.exe", [StringComparison]::OrdinalIgnoreCase)) {
        return $false
    }

    $fileArg = Get-FastUpdateFileArgument -Arguments ([string]$action.Arguments)
    if ([string]::IsNullOrWhiteSpace($fileArg)) { return $false }

    try {
        $resolvedPanelRoot = Resolve-FastAbsolutePanelRoot -PanelRoot $PanelRoot
        $expectedScript = [System.IO.Path]::GetFullPath((Join-Path $resolvedPanelRoot "scheduled_update.ps1"))
        $actualScript = [System.IO.Path]::GetFullPath($fileArg)
        return [string]::Equals($actualScript, $expectedScript, [StringComparison]::OrdinalIgnoreCase)
    }
    catch {
        return $false
    }
}

function Get-FastUpdateDefaultTaskOperations {
    return @{
        GetTask = {
            param($taskPath, $taskName)
            try {
                return Get-ScheduledTask -TaskPath $taskPath -TaskName $taskName -ErrorAction Stop
            }
            catch {
                $errText = [string]$_.Exception.Message
                if ($_.CategoryInfo.Category -eq [System.Management.Automation.ErrorCategory]::ObjectNotFound -or
                    $errText -match 'cannot find|找不到|No MSFT_ScheduledTask') {
                    return $null
                }
                throw
            }
        }
        RegisterTask = {
            param($taskPath, $taskName, $taskDefinition)
            return Register-ScheduledTask -TaskPath $taskPath -TaskName $taskName -InputObject $taskDefinition -Force -ErrorAction Stop
        }
        UnregisterTask = {
            param($taskPath, $taskName)
            Unregister-ScheduledTask -TaskPath $taskPath -TaskName $taskName -Confirm:$false -ErrorAction Stop
        }
    }
}

function New-FastUpdateTaskDefinitions {
    param(
        [Parameter(Mandatory = $true)]
        [string]$PanelRoot,
        [string]$TaskPath = $script:FastUpdateTaskPath,
        [string]$UserId,
        [datetime]$ReferenceTime = (Get-Date)
    )
    $resolvedPanelRoot = Resolve-FastAbsolutePanelRoot -PanelRoot $PanelRoot
    $normalizedTaskPath = ConvertTo-FastNormalizedTaskPath -TaskPath $TaskPath
    $scheduledScript = Join-Path $resolvedPanelRoot "scheduled_update.ps1"
    $psExe = Get-FastUpdatePowerShellPath

    $principal = if (-not [string]::IsNullOrWhiteSpace($UserId)) {
        New-ScheduledTaskPrincipal -UserId $UserId -LogonType Interactive -RunLevel Limited
    }
    else {
        New-ScheduledTaskPrincipal -GroupId $script:FastUpdateUsersGroupSid -RunLevel Limited
    }

    $settings = New-ScheduledTaskSettingsSet `
        -StartWhenAvailable `
        -AllowStartIfOnBatteries `
        -DontStopIfGoingOnBatteries `
        -MultipleInstances IgnoreNew `
        -ExecutionTimeLimit (New-TimeSpan -Minutes 2) `
        -Hidden
    $settings.WakeToRun = $false
    $settings.RestartCount = 0

    $logonTrigger = New-ScheduledTaskTrigger -AtLogOn
    $logonTrigger.Delay = "PT30S"
    $logonArgs = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$scheduledScript`" -Trigger Logon"
    $logonAction = New-ScheduledTaskAction -Execute $psExe -Argument $logonArgs -WorkingDirectory $resolvedPanelRoot
    $logonTask = New-ScheduledTask `
        -Action $logonAction `
        -Trigger $logonTrigger `
        -Principal $principal `
        -Settings $settings `
        -Description "極速注音（FastBopomofo）開機登入後自動檢查更新（普通使用者權限，無密碼儲存）。"

    $dailyTrigger = New-ScheduledTaskTrigger -Daily -At "12:00"
    $dailyStart = New-Object datetime ($ReferenceTime.Year, $ReferenceTime.Month, $ReferenceTime.Day, 12, 0, 0)
    $dailyTrigger.StartBoundary = $dailyStart.ToString("yyyy-MM-ddTHH:mm:ss")
    $dailyArgs = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$scheduledScript`" -Trigger Daily"
    $dailyAction = New-ScheduledTaskAction -Execute $psExe -Argument $dailyArgs -WorkingDirectory $resolvedPanelRoot
    $dailyTask = New-ScheduledTask `
        -Action $dailyAction `
        -Trigger $dailyTrigger `
        -Principal $principal `
        -Settings $settings `
        -Description "極速注音（FastBopomofo）每日 12:00 自動檢查更新（錯過補跑，普通使用者權限，無密碼儲存）。"

    return @(
        [pscustomobject]@{
            TaskPath   = $normalizedTaskPath
            TaskName   = $script:FastUpdateLogonTaskName
            Trigger    = "Logon"
            Definition = $logonTask
        },
        [pscustomobject]@{
            TaskPath   = $normalizedTaskPath
            TaskName   = $script:FastUpdateDailyTaskName
            Trigger    = "Daily"
            Definition = $dailyTask
        }
    )
}

function Register-FastUpdateTasks {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$PanelRoot,
        [string]$TaskPath = $script:FastUpdateTaskPath,
        [string]$UserId,
        [hashtable]$TaskOperations
    )

    $resolvedPanelRoot = Resolve-FastAbsolutePanelRoot -PanelRoot $PanelRoot
    $normalizedTaskPath = ConvertTo-FastNormalizedTaskPath -TaskPath $TaskPath
    $scheduledScript = Join-Path $resolvedPanelRoot "scheduled_update.ps1"
    if (-not (Test-Path -LiteralPath $scheduledScript)) {
        throw "找不到 scheduled_update.ps1：$scheduledScript"
    }

    $ops = if ($null -ne $TaskOperations) { $TaskOperations } else { Get-FastUpdateDefaultTaskOperations }
    $taskSpecs = New-FastUpdateTaskDefinitions -PanelRoot $resolvedPanelRoot -TaskPath $normalizedTaskPath -UserId $UserId
    $allowedNames = @($taskSpecs | ForEach-Object { $_.TaskName })

    # 先確認所有目標名稱都沒有被其他安裝或其他程式佔用，避免只更新一半。
    foreach ($spec in $taskSpecs) {
        $existing = & $ops.GetTask $spec.TaskPath $spec.TaskName
        if ($null -ne $existing) {
            if (-not (Test-FastUpdateTaskOwnedByPanelRoot -Task $existing -PanelRoot $resolvedPanelRoot -TaskPath $normalizedTaskPath -AllowedTaskNames $allowedNames)) {
                throw "排程工作 $($spec.TaskPath)$($spec.TaskName) 已存在且不屬於 $resolvedPanelRoot，為保護其他工作已中止登記。"
            }
        }
    }

    $registered = New-Object System.Collections.Generic.List[string]
    foreach ($spec in $taskSpecs) {
        [void](& $ops.RegisterTask $spec.TaskPath $spec.TaskName $spec.Definition)
        $registered.Add("$($spec.TaskPath)$($spec.TaskName)")
    }

    return @{
        Ok         = $true
        PanelRoot  = $resolvedPanelRoot
        TaskPath   = $normalizedTaskPath
        Registered = @($registered)
    }
}

function Unregister-FastUpdateTasks {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$PanelRoot,
        [string]$TaskPath = $script:FastUpdateTaskPath,
        [hashtable]$TaskOperations
    )

    $resolvedPanelRoot = Resolve-FastAbsolutePanelRoot -PanelRoot $PanelRoot
    $normalizedTaskPath = ConvertTo-FastNormalizedTaskPath -TaskPath $TaskPath
    $ops = if ($null -ne $TaskOperations) { $TaskOperations } else { Get-FastUpdateDefaultTaskOperations }
    $allowedNames = @($script:FastUpdateLogonTaskName, $script:FastUpdateDailyTaskName)

    $removed = New-Object System.Collections.Generic.List[string]
    $skipped = New-Object System.Collections.Generic.List[string]
    $missing = New-Object System.Collections.Generic.List[string]

    foreach ($taskName in $allowedNames) {
        $existing = & $ops.GetTask $normalizedTaskPath $taskName
        if ($null -eq $existing) {
            $missing.Add("$normalizedTaskPath$taskName")
            continue
        }
        if (-not (Test-FastUpdateTaskOwnedByPanelRoot -Task $existing -PanelRoot $resolvedPanelRoot -TaskPath $normalizedTaskPath -AllowedTaskNames $allowedNames)) {
            $skipped.Add("$normalizedTaskPath$taskName")
            continue
        }
        [void](& $ops.UnregisterTask $normalizedTaskPath $taskName)
        $removed.Add("$normalizedTaskPath$taskName")
    }

    return @{
        Ok        = $true
        PanelRoot = $resolvedPanelRoot
        TaskPath  = $normalizedTaskPath
        Removed   = @($removed)
        Skipped   = @($skipped)
        Missing   = @($missing)
    }
}
