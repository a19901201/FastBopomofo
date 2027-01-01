$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "module_transaction.ps1")

function Find-PimeInstallRoot {
    param([string[]]$RegistryPaths)
    foreach ($registryPath in $RegistryPaths) {
        if (Test-Path -LiteralPath $registryPath) {
            $root = (Get-Item -LiteralPath $registryPath).GetValue("")
            if ($root -and (Test-Path -LiteralPath $root)) {
                return $root
            }
        }
    }
    return $null
}

function Test-FastBopomofoPathUnderRoot {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$RootPath
    )
    if ([string]::IsNullOrWhiteSpace($Path) -or [string]::IsNullOrWhiteSpace($RootPath)) {
        return $false
    }
    try {
        $canonicalPath = [IO.Path]::GetFullPath($Path).TrimEnd("\")
        $canonicalRoot = [IO.Path]::GetFullPath($RootPath).TrimEnd("\")
        return $canonicalPath.Equals($canonicalRoot, [StringComparison]::OrdinalIgnoreCase) -or
            $canonicalPath.StartsWith($canonicalRoot + "\", [StringComparison]::OrdinalIgnoreCase)
    }
    catch {
        return $false
    }
}

function Test-FastBopomofoControlPanelCommandLine {
    param(
        [AllowNull()][string]$CommandLine,
        [Parameter(Mandatory = $true)][string]$ModulePath
    )
    if ([string]::IsNullOrWhiteSpace($CommandLine)) {
        return $false
    }
    $pattern = '(?i)-File\s+(?:"([^"]+)"|([^\s"]+))'
    $match = [regex]::Match($CommandLine, $pattern)
    if (-not $match.Success) {
        return $false
    }
    $scriptPath = if ($match.Groups[1].Success) { $match.Groups[1].Value } else { $match.Groups[2].Value }
    $leaf = [IO.Path]::GetFileName($scriptPath)
    if ($leaf -notin @("FastBopomofoControlPanel.ps1", "SmartPriorityControlPanel.ps1")) {
        return $false
    }
    return Test-FastBopomofoPathUnderRoot -Path $scriptPath -RootPath $ModulePath
}

function Stop-FastBopomofoHelperAndPanel {
    param(
        [Parameter(Mandatory = $true)][string]$ModulePath
    )
    $targets = @{}
    foreach ($name in @("FastBopomofoCandidateUI", "SmartPriorityCandidateUI")) {
        foreach ($process in @(Get-Process -Name $name -ErrorAction SilentlyContinue)) {
            $exePath = $null
            try { $exePath = $process.Path } catch {}
            if (-not $exePath) {
                try {
                    $cim = Get-CimInstance Win32_Process -Filter ("ProcessId=" + $process.Id) -ErrorAction SilentlyContinue
                    if ($cim) { $exePath = $cim.ExecutablePath }
                }
                catch {}
            }
            if ($exePath -and (Test-FastBopomofoPathUnderRoot -Path $exePath -RootPath $ModulePath)) {
                $targets[$process.Id] = $process
            }
        }
    }

    $panels = @(
        Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" -ErrorAction SilentlyContinue |
            Where-Object {
                Test-FastBopomofoControlPanelCommandLine -CommandLine $_.CommandLine -ModulePath $ModulePath
            }
    )
    foreach ($panel in $panels) {
        $process = Get-Process -Id $panel.ProcessId -ErrorAction SilentlyContinue
        if ($process) {
            $targets[$process.Id] = $process
        }
    }

    foreach ($process in $targets.Values) {
        Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
    }
    foreach ($process in $targets.Values) {
        $exited = $false
        try { $exited = $process.WaitForExit(5000) } catch {}
        if (-not $exited -and (Get-Process -Id $process.Id -ErrorAction SilentlyContinue)) {
            throw "Timed out waiting for FastBopomofo helper or control panel to exit (PID $($process.Id))."
        }
    }
}

function Test-FastBopomofoShortcutOwned {
    param(
        [Parameter(Mandatory = $true)][string]$ShortcutPath,
        [AllowNull()][string]$ModulePath
    )
    if (-not (Test-Path -LiteralPath $ShortcutPath -PathType Leaf)) {
        return $false
    }
    try {
        $shell = New-Object -ComObject WScript.Shell
        $shortcut = $shell.CreateShortcut($ShortcutPath)
        $combined = (($shortcut.TargetPath, $shortcut.Arguments, $shortcut.WorkingDirectory) -join " ")
        if ([string]::IsNullOrWhiteSpace($combined)) {
            return $false
        }
        if ($ModulePath) {
            $canonicalModule = [IO.Path]::GetFullPath($ModulePath).TrimEnd("\")
            if ($combined.IndexOf($canonicalModule + '\', [StringComparison]::OrdinalIgnoreCase) -ge 0 -or
                $shortcut.WorkingDirectory -eq $canonicalModule) {
                return $true
            }
        }
        return $combined -match '(?i)\\input_methods\\fast_bopomofo(?:\\|"|\s|$)'
    }
    catch {
        return $false
    }
}

function Remove-DirectoryWithRetry {
    param([string]$Path)
    for ($attempt = 1; $attempt -le 10; $attempt++) {
        if (-not (Test-Path -LiteralPath $Path)) { return }
        try {
            Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
            return
        }
        catch {
            if ($attempt -eq 10) { throw }
            Start-Sleep -Milliseconds 500
        }
    }
}

$profileGuid = "{C9EEDE52-A445-489B-ABEA-A58A16CB90EE}"
$textServiceGuid = "{35F67E9D-A54D-4177-9697-8B0AB71A9E04}"
$tip = "0404:$textServiceGuid$profileGuid"
$moduleName = "fast_bopomofo"
$productName = "極速注音"
$logRoot = Join-Path $env:ProgramData "FastBopomofo"
$logPath = Join-Path $logRoot "uninstall.log"
$moduleTransactionMutex = $null
$pimeWasQuitForTransaction = $false
$targetModule = $null
$launcher = $null
New-Item -ItemType Directory -Path $logRoot -Force | Out-Null
Start-Transcript -LiteralPath $logPath -Force | Out-Null

try {
    $registryPaths = @(
        "HKLM:\Software\PIME",
        "HKLM:\Software\WOW6432Node\PIME"
    )
    $installRoot = Find-PimeInstallRoot -RegistryPaths $registryPaths

    if ($installRoot -and (Test-Path -LiteralPath $installRoot)) {
        $resolvedRoot = (Resolve-Path -LiteralPath $installRoot).Path.TrimEnd("\")
        $allowedRoots = @(
            [Environment]::GetFolderPath([Environment+SpecialFolder]::ProgramFiles),
            [Environment]::GetFolderPath([Environment+SpecialFolder]::ProgramFilesX86)
        ) | Where-Object { $_ }
        if (-not ($allowedRoots | Where-Object {
            $resolvedRoot.StartsWith($_.TrimEnd("\") + "\", [StringComparison]::OrdinalIgnoreCase)
        })) {
            throw "The PIME directory is outside Program Files: $resolvedRoot"
        }
        $targetModule = Join-Path $resolvedRoot "python\input_methods\$moduleName"
        $expectedTarget = [IO.Path]::GetFullPath((Join-Path $resolvedRoot "python\input_methods\$moduleName"))
        if ([IO.Path]::GetFullPath($targetModule) -ne $expectedTarget) {
            throw "Refusing to remove an unexpected module path."
        }
        $moduleTransactionMutex = Enter-FastBopomofoModuleTransactionLock -PimeRoot $resolvedRoot
        Assert-FastBopomofoInstalledOwner -Path $targetModule
        $launcher = Join-Path $resolvedRoot "PIMELauncher.exe"
        if (Test-Path -LiteralPath $launcher) {
            Start-Process -FilePath $launcher -ArgumentList "/quit" -Wait
            $pimeWasQuitForTransaction = $true
        }
        # Only stop helpers and control panels running from this module path.
        Stop-FastBopomofoHelperAndPanel -ModulePath $targetModule
        Recover-FastBopomofoModuleTransaction -PimeRoot $resolvedRoot | Out-Null
        $panelRoot = Join-Path $targetModule 'control_panel'
        if (Test-Path -LiteralPath $targetModule) {
            Assert-FastBopomofoInstalledOwner -Path $targetModule
        }
        $taskHelper = Join-Path $PSScriptRoot 'update_tasks.ps1'
        if (-not (Test-Path -LiteralPath $taskHelper -PathType Leaf)) {
            $taskHelper = Join-Path $panelRoot 'update_tasks.ps1'
        }
        if (Test-Path -LiteralPath $taskHelper -PathType Leaf) {
            . $taskHelper
            Unregister-FastUpdateTasks -PanelRoot $panelRoot
        }
        if (Test-Path -LiteralPath $targetModule) {
            Remove-DirectoryWithRetry -Path $targetModule
        }
    }

    $languages = Get-WinUserLanguageList
    $changed = $false
    foreach ($language in $languages) {
        if ($language.InputMethodTips -contains $tip) {
            $language.InputMethodTips.Remove($tip) | Out-Null
            $changed = $true
        }
    }
    $override = Get-WinDefaultInputMethodOverride
    if ($override -and $override.InputMethodTip -eq $tip) {
        $fallback = $null
        foreach ($language in $languages) {
            if ($language.InputMethodTips.Count -gt 0) {
                $fallback = $language.InputMethodTips[0]
                break
            }
        }
        if ($fallback) {
            Set-WinDefaultInputMethodOverride -InputTip $fallback
        }
    }
    if ($changed) {
        Set-WinUserLanguageList -LanguageList $languages -Force
    }

    # 兩個位置都要檢查，但只移除可確認指向本產品 fast_bopomofo 模組的捷徑。
    $programsRoots = @(
        [Environment]::GetFolderPath([Environment+SpecialFolder]::CommonPrograms),
        [Environment]::GetFolderPath([Environment+SpecialFolder]::Programs)
    )
    foreach ($programs in $programsRoots) {
        if (-not $programs) { continue }
        $shortcutRoot = Join-Path $programs $productName
        foreach ($name in @("轉換錯誤回報工具.lnk", "極速注音 控制台.lnk")) {
            $shortcutPath = Join-Path $shortcutRoot $name
            if (Test-FastBopomofoShortcutOwned -ShortcutPath $shortcutPath -ModulePath $targetModule) {
                Remove-Item -LiteralPath $shortcutPath -Force
            }
        }
        if ((Test-Path -LiteralPath $shortcutRoot) -and
            -not (Get-ChildItem -LiteralPath $shortcutRoot -Force)) {
            Remove-Item -LiteralPath $shortcutRoot -Force
        }
    }

    $desktopRoots = @(
        [Environment]::GetFolderPath([Environment+SpecialFolder]::CommonDesktopDirectory),
        [Environment]::GetFolderPath([Environment+SpecialFolder]::Desktop)
    )
    foreach ($desktop in $desktopRoots) {
        if (-not $desktop) { continue }
        $desktopShortcut = Join-Path $desktop "極速注音.lnk"
        if (Test-FastBopomofoShortcutOwned -ShortcutPath $desktopShortcut -ModulePath $targetModule) {
            Remove-Item -LiteralPath $desktopShortcut -Force
        }
    }

    # Remove only this language profile. PIME and every other PIME input
    # method are shared and must remain registered.
    $profileKeys = @(
        "Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\CTF\TIP\$textServiceGuid\LanguageProfile\0x00000404\$profileGuid",
        "Registry::HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Microsoft\CTF\TIP\$textServiceGuid\LanguageProfile\0x00000404\$profileGuid"
    )
    foreach ($profileKey in $profileKeys) {
        if (Test-Path -LiteralPath $profileKey) {
            Remove-Item -LiteralPath $profileKey -Recurse -Force
        }
    }

    if ($launcher -and (Test-Path -LiteralPath $launcher)) {
        Start-Process -FilePath "explorer.exe" -ArgumentList ('"' + $launcher + '"')
        $pimeWasQuitForTransaction = $false
    }
    Write-Output "FastBopomofo was removed; PIME, other input methods, and user learning data were preserved."
}
catch {
    Write-Output "解除安裝失敗: $($_.Exception.Message)"
    Write-Output $_.InvocationInfo.PositionMessage
    Write-Output $_.ScriptStackTrace
    throw
}
finally {
    try {
        if ($pimeWasQuitForTransaction -and $launcher -and (Test-Path -LiteralPath $launcher)) {
            try {
                Start-Process -FilePath "explorer.exe" -ArgumentList ('"' + $launcher + '"')
            }
            catch {
                Write-Output "Could not restart PIME after the module transaction: $($_.Exception.Message)"
            }
        }
    }
    finally {
        try {
            if ($null -ne $moduleTransactionMutex) {
                Exit-FastBopomofoModuleTransactionLock -Mutex $moduleTransactionMutex
            }
        }
        finally {
            $moduleTransactionMutex = $null
            Stop-Transcript | Out-Null
        }
    }
}
