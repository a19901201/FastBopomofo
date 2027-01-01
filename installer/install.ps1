param(
    [Parameter(Mandatory = $true)]
    [string]$PayloadRoot
)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "module_transaction.ps1")

function Find-PimeInstallRoot {
    param([string[]]$RegistryPaths)
    foreach ($registryPath in $RegistryPaths) {
        if (Test-Path -LiteralPath $registryPath) {
            $root = (Get-Item -LiteralPath $registryPath).GetValue("")
            # A leftover key whose directory was deleted by hand must count as
            # "not installed". Trusting the bare value skipped the bundled
            # PIME installer and failed one step later with "A valid PIME
            # installation directory was not found".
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
    # Only terminate helpers and control panels running from THIS product's
    # installed module directory. Never touch processes belonging to upstream
    # Smart Priority Bopomofo or any unrelated path.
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

function Write-FastBopomofoFallbackLauncher {
    param(
        [Parameter(Mandatory = $true)][string]$PanelDirectory
    )
    $fallbackPath = Join-Path $PanelDirectory "launch_panel_fallback.vbs"
    $lines = @(
        'Option Explicit',
        'Dim fso, shell, panelDir, windir, powershell, mode, launchScript, panelScript, cmd',
        'Set fso = CreateObject("Scripting.FileSystemObject")',
        'Set shell = CreateObject("WScript.Shell")',
        'panelDir = fso.GetParentFolderName(WScript.ScriptFullName)',
        'windir = shell.ExpandEnvironmentStrings("%WINDIR%")',
        'powershell = fso.BuildPath(windir, "System32\WindowsPowerShell\v1.0\powershell.exe")',
        'mode = "panel"',
        'If WScript.Arguments.Count > 0 Then',
        '    mode = LCase(WScript.Arguments(0))',
        'End If',
        'launchScript = fso.BuildPath(panelDir, "launch_fast_bopomofo.ps1")',
        'panelScript = fso.BuildPath(panelDir, "FastBopomofoControlPanel.ps1")',
        'If mode = "desktop" Then',
        '    If fso.FileExists(launchScript) Then',
        '        cmd = """" & powershell & """ -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File """ & launchScript & """ -NoPanel"',
        '        shell.Run cmd, 0, True',
        '    End If',
        'End If',
        'If fso.FileExists(panelScript) Then',
        '    cmd = """" & powershell & """ -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File """ & panelScript & """"',
        '    shell.Run cmd, 0, False',
        'End If'
    )
    [IO.File]::WriteAllText($fallbackPath, ($lines -join "`r`n") + "`r`n", [Text.Encoding]::ASCII)
    return $fallbackPath
}

function Resolve-FastBopomofoShortcutLaunchSpec {
    param(
        [Parameter(Mandatory = $true)][ValidateSet("panel", "desktop")][string]$Mode,
        [Parameter(Mandatory = $true)][string]$PimeRoot,
        [Parameter(Mandatory = $true)][string]$PanelDirectory,
        [string]$WindowsDirectory = $env:WINDIR
    )
    $pythonw = Join-Path $PimeRoot "python\python3\pythonw.exe"
    $pywLauncher = Join-Path $PanelDirectory "launch_panel.pyw"
    if ((Test-Path -LiteralPath $pythonw -PathType Leaf) -and
        (Test-Path -LiteralPath $pywLauncher -PathType Leaf)) {
        return [pscustomobject]@{
            Kind       = "pythonw"
            TargetPath = $pythonw
            Arguments  = '"' + $pywLauncher + '" ' + $Mode
        }
    }

    $wscript = Join-Path $WindowsDirectory "System32\wscript.exe"
    if (Test-Path -LiteralPath $wscript -PathType Leaf) {
        $fallbackVbs = Write-FastBopomofoFallbackLauncher -PanelDirectory $PanelDirectory
        return [pscustomobject]@{
            Kind       = "wscript"
            TargetPath = $wscript
            Arguments  = '//B //Nologo "' + $fallbackVbs + '" ' + $Mode
        }
    }

    $powershell = Join-Path $WindowsDirectory "System32\WindowsPowerShell\v1.0\powershell.exe"
    $targetScript = if ($Mode -eq "desktop") {
        Join-Path $PanelDirectory "launch_fast_bopomofo.ps1"
    }
    else {
        Join-Path $PanelDirectory "FastBopomofoControlPanel.ps1"
    }
    return [pscustomobject]@{
        Kind       = "powershell"
        TargetPath = $powershell
        Arguments  = '-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "' + $targetScript + '"'
    }
}

function Test-FastBopomofoShortcutOwned {
    param(
        [Parameter(Mandatory = $true)][string]$ShortcutPath,
        [Parameter(Mandatory = $true)][string]$ModulePath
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
        $canonicalModule = [IO.Path]::GetFullPath($ModulePath).TrimEnd("\")
        $escapedModule = [regex]::Escape($canonicalModule)
        if ($combined -match ("(?i)(?:^|[\s`"])" + $escapedModule + '(?:\\|"|\s|$)')) {
            return $true
        }
        return $combined -match '(?i)\\input_methods\\fast_bopomofo(?:\\|"|\s|$)'
    }
    catch {
        return $false
    }
}

$textServiceGuid = "{35F67E9D-A54D-4177-9697-8B0AB71A9E04}"
$expectedProfileGuid = "{C9EEDE52-A445-489B-ABEA-A58A16CB90EE}"
$moduleName = "fast_bopomofo"
$logRoot = Join-Path $env:ProgramData "FastBopomofo"
$logPath = Join-Path $logRoot "install.log"
$moduleTransactionMutex = $null
$pimeWasQuitForTransaction = $false
$launcher = $null
New-Item -ItemType Directory -Path $logRoot -Force | Out-Null
Start-Transcript -LiteralPath $logPath -Force | Out-Null

try {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw "Administrator privileges are required."
    }

    $overlayModule = Join-Path $PayloadRoot "overlay\python\input_methods\$moduleName"
    $imeJsonPath = Join-Path $overlayModule "ime.json"
    $pimeInstaller = Join-Path $PayloadRoot "PIME-1.3.0-stable-setup.exe"
    if (-not (Test-Path -LiteralPath $imeJsonPath -PathType Leaf)) {
        throw "The input-method payload is missing."
    }
    $imeMeta = [IO.File]::ReadAllText($imeJsonPath, [Text.Encoding]::UTF8) | ConvertFrom-Json
    $profileGuid = [string]$imeMeta.guid
    if (-not $profileGuid.Equals($expectedProfileGuid, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Unexpected FastBopomofo profile GUID in ime.json: '$profileGuid'"
    }
    $productName = if ($imeMeta.name) { [string]$imeMeta.name } else { "極速注音" }
    $tip = "0404:$textServiceGuid$expectedProfileGuid"

    if (-not (Test-Path -LiteralPath $pimeInstaller -PathType Leaf)) {
        throw "The bundled PIME installer is missing."
    }

    $signature = Get-AuthenticodeSignature -LiteralPath $pimeInstaller
    if ($signature.Status -ne [System.Management.Automation.SignatureStatus]::Valid) {
        throw "The bundled PIME installer signature is invalid: $($signature.Status)"
    }

    $registryPaths = @(
        "HKLM:\Software\PIME",
        "HKLM:\Software\WOW6432Node\PIME"
    )
    $installRoot = Find-PimeInstallRoot -RegistryPaths $registryPaths

    # PIME is shared infrastructure. Install the bundled signed version only
    # when no usable PIME is present; never downgrade or replace an existing
    # version.
    if (-not $installRoot) {
        $process = Start-Process -FilePath $pimeInstaller -ArgumentList "/S" -Wait -PassThru
        if ($process.ExitCode -ne 0) {
            throw "PIME installation failed with exit code $($process.ExitCode)."
        }
        $installRoot = Find-PimeInstallRoot -RegistryPaths $registryPaths
    }

    if (-not $installRoot -or -not (Test-Path -LiteralPath $installRoot)) {
        throw "A valid PIME installation directory was not found."
    }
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

    $targetParent = Join-Path $resolvedRoot "python\input_methods"
    $targetModule = Join-Path $targetParent $moduleName
    $expectedTarget = [IO.Path]::GetFullPath((Join-Path $resolvedRoot "python\input_methods\$moduleName"))
    if ([IO.Path]::GetFullPath($targetModule) -ne $expectedTarget) {
        throw "Refusing to write to an unexpected module path."
    }

    # Serialize install, recovery, and uninstall for this PIME root.
    $moduleTransactionMutex = Enter-FastBopomofoModuleTransactionLock -PimeRoot $resolvedRoot
    Assert-FastBopomofoInstalledOwner -Path $targetModule
    $launcher = Join-Path $resolvedRoot "PIMELauncher.exe"
    $staleTransactions = @(Get-FastBopomofoModuleTransactionRoots -PimeRoot $resolvedRoot)
    if ($staleTransactions.Count -gt 0) {
        if (Test-Path -LiteralPath $launcher) {
            Start-Process -FilePath $launcher -ArgumentList "/quit" -Wait
            $pimeWasQuitForTransaction = $true
        }
        Stop-FastBopomofoHelperAndPanel -ModulePath $targetModule
        Recover-FastBopomofoModuleTransaction -PimeRoot $resolvedRoot | Out-Null
        Assert-FastBopomofoInstalledOwner -Path $targetModule
    }

    if ((Test-Path -LiteralPath $launcher) -and -not $pimeWasQuitForTransaction) {
        Start-Process -FilePath $launcher -ArgumentList "/quit" -Wait
        $pimeWasQuitForTransaction = $true
    }

    # The out-of-process candidate window lives inside the module directory and
    # holds its own executable open, which would block replacing that
    # directory. Only processes running from our own module path are stopped.
    Stop-FastBopomofoHelperAndPanel -ModulePath $targetModule

    $embeddedPython = Join-Path $resolvedRoot "python\python3\python.exe"
    $modulePython = if (Test-Path -LiteralPath $embeddedPython) { $embeddedPython } else { $null }
    Install-FastBopomofoModuleTransaction `
        -SourceDirectory $overlayModule `
        -TargetDirectory $targetModule `
        -TransactionParent (Join-Path $resolvedRoot "python") `
        -PythonExecutable $modulePython `
        -LockAlreadyHeld

    # 捷徑一律放「所有使用者」的位置，避免提權者與操作者不同帳號時桌面空白。
    $shortcutIcon = (Join-Path $targetModule "icon.ico") + ',0'
    $feedbackTool = Join-Path $targetModule "feedback-report.ps1"
    if (Test-Path -LiteralPath $feedbackTool) {
        $programs = [Environment]::GetFolderPath([Environment+SpecialFolder]::CommonPrograms)
        $shortcutRoot = Join-Path $programs $productName
        New-Item -ItemType Directory -Path $shortcutRoot -Force | Out-Null
        $shortcutPath = Join-Path $shortcutRoot "轉換錯誤回報工具.lnk"
        $powershell = Join-Path $env:WINDIR "System32\WindowsPowerShell\v1.0\powershell.exe"
        $shell = New-Object -ComObject WScript.Shell
        $shortcut = $shell.CreateShortcut($shortcutPath)
        $shortcut.TargetPath = $powershell
        $shortcut.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $feedbackTool + '"'
        $shortcut.WorkingDirectory = $targetModule
        $shortcut.Description = "檢查、移除或回報極速注音的轉換錯誤"
        $shortcut.IconLocation = $shortcutIcon
        $shortcut.Save()
    }

    $panelDir = Join-Path $targetModule "control_panel"
    $controlPanel = Join-Path $panelDir "FastBopomofoControlPanel.ps1"
    if (Test-Path -LiteralPath $controlPanel) {
        $programs = [Environment]::GetFolderPath([Environment+SpecialFolder]::CommonPrograms)
        $shortcutRoot = Join-Path $programs $productName
        New-Item -ItemType Directory -Path $shortcutRoot -Force | Out-Null
        $spec = Resolve-FastBopomofoShortcutLaunchSpec -Mode "panel" -PimeRoot $resolvedRoot -PanelDirectory $panelDir
        $shell = New-Object -ComObject WScript.Shell
        $shortcut = $shell.CreateShortcut((Join-Path $shortcutRoot "極速注音 控制台.lnk"))
        $shortcut.TargetPath = $spec.TargetPath
        $shortcut.Arguments = $spec.Arguments
        $shortcut.WorkingDirectory = $panelDir
        $shortcut.Description = "檢視狀態、開關功能、管理個人詞庫與查看按鍵對照"
        $shortcut.IconLocation = $shortcutIcon
        $shortcut.Save()
    }

    $launcherScript = Join-Path $panelDir "launch_fast_bopomofo.ps1"
    if (Test-Path -LiteralPath $launcherScript) {
        $desktop = [Environment]::GetFolderPath([Environment+SpecialFolder]::CommonDesktopDirectory)
        $spec = Resolve-FastBopomofoShortcutLaunchSpec -Mode "desktop" -PimeRoot $resolvedRoot -PanelDirectory $panelDir
        $shell = New-Object -ComObject WScript.Shell
        $shortcut = $shell.CreateShortcut((Join-Path $desktop "極速注音.lnk"))
        $shortcut.TargetPath = $spec.TargetPath
        $shortcut.Arguments = $spec.Arguments
        $shortcut.WorkingDirectory = $panelDir
        $shortcut.Description = "啟動極速注音並開啟控制台"
        $shortcut.IconLocation = $shortcutIcon
        $shortcut.Save()
    }

    # 僅在可確認指向本產品模組目錄時，清理早期放在提權者個人資料夾的捷徑。
    $legacyDesktop = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::Desktop)) "極速注音.lnk"
    if (Test-FastBopomofoShortcutOwned -ShortcutPath $legacyDesktop -ModulePath $targetModule) {
        Remove-Item -LiteralPath $legacyDesktop -Force -ErrorAction SilentlyContinue
    }
    $legacyPrograms = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::Programs)) $productName
    if (Test-Path -LiteralPath $legacyPrograms -PathType Container) {
        foreach ($legacyItem in @(Get-ChildItem -LiteralPath $legacyPrograms -Filter "*.lnk" -File -ErrorAction SilentlyContinue)) {
            if (Test-FastBopomofoShortcutOwned -ShortcutPath $legacyItem.FullName -ModulePath $targetModule) {
                Remove-Item -LiteralPath $legacyItem.FullName -Force -ErrorAction SilentlyContinue
            }
        }
        if (-not (Get-ChildItem -LiteralPath $legacyPrograms -Force -ErrorAction SilentlyContinue)) {
            Remove-Item -LiteralPath $legacyPrograms -Force -ErrorAction SilentlyContinue
        }
    }

    # Never replace or overwrite PIME's shared PIMETextService.dll binaries;
    # only run regsvr32 so PIME registers our new profile GUID alongside every
    # existing input method without disturbing them.
    $x86Dll = Join-Path $resolvedRoot "x86\PIMETextService.dll"
    $x64Dll = Join-Path $resolvedRoot "x64\PIMETextService.dll"
    if (Test-Path -LiteralPath $x86Dll) {
        & (Join-Path $env:WINDIR "SysWOW64\regsvr32.exe") /s $x86Dll
        if ($LASTEXITCODE -ne 0) { throw "The 32-bit PIME profile registration failed." }
    }
    if (Test-Path -LiteralPath $x64Dll) {
        & (Join-Path $env:WINDIR "System32\regsvr32.exe") /s $x64Dll
        if ($LASTEXITCODE -ne 0) { throw "The 64-bit PIME profile registration failed." }
    }

    # Preserve other input methods, their ordering, and any existing default
    # input method choice. Append FastBopomofo only when it is not yet listed.
    $languages = Get-WinUserLanguageList
    $language = $languages | Where-Object {
        $_.LanguageTag -in @("zh-Hant-TW", "zh-TW")
    } | Select-Object -First 1
    $languageListChanged = $false
    if (-not $language) {
        $language = (New-WinUserLanguageList "zh-Hant-TW")[0]
        $languages.Add($language)
        $languageListChanged = $true
    }
    if ($language.InputMethodTips -notcontains $tip) {
        $language.InputMethodTips.Add($tip) | Out-Null
        $languageListChanged = $true
    }
    if ($languageListChanged) {
        Set-WinUserLanguageList -LanguageList $languages -Force
    }

    # Explorer owns the normal desktop token, so this starts PIME without
    # accidentally leaving the launcher elevated.
    if (Test-Path -LiteralPath $launcher) {
        Start-Process -FilePath "explorer.exe" -ArgumentList ('"' + $launcher + '"')
        $pimeWasQuitForTransaction = $false
    }
    # A disabled Task Scheduler must not leave the IME without an uninstaller.
    try {
        $panelRoot = Join-Path $targetModule 'control_panel'
        . (Join-Path $panelRoot 'update_tasks.ps1')
        Register-FastUpdateTasks -PanelRoot $panelRoot
    }
    catch { Write-Warning "自動檢查更新排程未建立，仍可手動檢查：$($_.Exception.Message)" }
    Write-Output "Installed: $targetModule"
}
catch {
    Write-Output "安裝失敗: $($_.Exception.Message)"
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
                Write-Output "無法在交易結束後重新啟動 PIME：$($_.Exception.Message)"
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
            Stop-Transcript | Out-Null
        }
    }
}
