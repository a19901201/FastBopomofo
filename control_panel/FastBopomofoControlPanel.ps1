# 極速注音 控制台
#
# 一個殼，加上 modules\ 底下各自獨立的分頁模組。殼不知道任何一個模組在做什麼：
# 它只負責找出模組、依序載入、把每個模組回傳的控制項放進側欄導覽頁面。
#
# 模組合約：modules\*.ps1 執行後必須輸出一個雜湊表
#     @{ Name = "分頁標題"; Order = 10; Build = { param($Context) <控制項> } }
# Build 收到共用的 $Context（路徑、狀態、主題），回傳一個 Windows.Forms.Control。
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
. (Join-Path $PSScriptRoot "input_methods.ps1")

function Enable-DoubleBuffer {
    param([System.Windows.Forms.Control]$Control)
    if (-not $Control) { return }
    try {
        $prop = $Control.GetType().GetProperty(
            "DoubleBuffered",
            [System.Reflection.BindingFlags]::Instance -bor [System.Reflection.BindingFlags]::NonPublic
        )
        if ($prop) { $prop.SetValue($Control, $true, $null) }
    }
    catch { }
}

$script:Theme = @{
    SidebarBg          = [System.Drawing.Color]::FromArgb(22, 48, 43)
    SidebarHover       = [System.Drawing.Color]::FromArgb(33, 69, 62)
    SidebarActive      = [System.Drawing.Color]::FromArgb(42, 98, 86)
    SidebarIndicator   = [System.Drawing.Color]::FromArgb(88, 184, 158)
    SidebarDivider     = [System.Drawing.Color]::FromArgb(37, 74, 66)
    SidebarText        = [System.Drawing.Color]::FromArgb(212, 227, 223)
    SidebarTextActive  = [System.Drawing.Color]::FromArgb(255, 255, 255)
    SidebarMuted       = [System.Drawing.Color]::FromArgb(149, 179, 171)
    SidebarBadgeBg     = [System.Drawing.Color]::FromArgb(36, 78, 69)
    SidebarFocus       = [System.Drawing.Color]::FromArgb(102, 199, 172)

    ContentBg          = [System.Drawing.Color]::FromArgb(250, 248, 244)
    HeaderBg           = [System.Drawing.Color]::FromArgb(253, 252, 250)
    CardBg             = [System.Drawing.Color]::FromArgb(255, 255, 255)
    SubtleBg           = [System.Drawing.Color]::FromArgb(243, 239, 232)
    Border             = [System.Drawing.Color]::FromArgb(226, 220, 209)
    HeaderBorder       = [System.Drawing.Color]::FromArgb(230, 224, 213)
    GridLine           = [System.Drawing.Color]::FromArgb(236, 231, 221)
    GridSelectBg       = [System.Drawing.Color]::FromArgb(227, 240, 236)

    TextPrimary        = [System.Drawing.Color]::FromArgb(30, 38, 35)
    TextSecondary      = [System.Drawing.Color]::FromArgb(91, 101, 97)
    TextMuted          = [System.Drawing.Color]::FromArgb(118, 126, 122)

    Accent             = [System.Drawing.Color]::FromArgb(30, 92, 78)
    AccentHover        = [System.Drawing.Color]::FromArgb(23, 75, 63)
    AccentDown         = [System.Drawing.Color]::FromArgb(18, 60, 50)
    AccentText         = [System.Drawing.Color]::FromArgb(255, 255, 255)

    ButtonBg           = [System.Drawing.Color]::FromArgb(255, 255, 255)
    ButtonHover        = [System.Drawing.Color]::FromArgb(239, 234, 225)
    ButtonDown         = [System.Drawing.Color]::FromArgb(229, 222, 211)
    ButtonBorder       = [System.Drawing.Color]::FromArgb(207, 199, 185)

    DangerText         = [System.Drawing.Color]::FromArgb(143, 45, 30)
    DangerBorder       = [System.Drawing.Color]::FromArgb(222, 195, 188)
    DangerHover        = [System.Drawing.Color]::FromArgb(251, 238, 236)
    DangerDown         = [System.Drawing.Color]::FromArgb(245, 222, 218)

    StatusOk           = [System.Drawing.Color]::FromArgb(20, 108, 67)
    StatusOkBg         = [System.Drawing.Color]::FromArgb(231, 244, 237)
    StatusWarn         = [System.Drawing.Color]::FromArgb(138, 90, 0)
    StatusWarnBg       = [System.Drawing.Color]::FromArgb(251, 242, 223)
    StatusError        = [System.Drawing.Color]::FromArgb(161, 38, 34)
    StatusErrorBg      = [System.Drawing.Color]::FromArgb(252, 236, 235)
}

$script:UiFont = New-Object System.Drawing.Font("Microsoft JhengHei UI", 9, [System.Drawing.FontStyle]::Regular)
$script:MonoFont = New-Object System.Drawing.Font("Consolas", 9.25, [System.Drawing.FontStyle]::Regular)
$script:Fonts = @{
    Body        = New-Object System.Drawing.Font("Microsoft JhengHei UI", 9.5, [System.Drawing.FontStyle]::Regular)
    BodyBold    = New-Object System.Drawing.Font("Microsoft JhengHei UI", 9.5, [System.Drawing.FontStyle]::Bold)
    Section     = New-Object System.Drawing.Font("Microsoft JhengHei UI", 10.5, [System.Drawing.FontStyle]::Bold)
    PageTitle   = New-Object System.Drawing.Font("Microsoft JhengHei UI", 14.5, [System.Drawing.FontStyle]::Bold)
    BrandTitle  = New-Object System.Drawing.Font("Microsoft JhengHei UI", 14, [System.Drawing.FontStyle]::Bold)
    BrandGlyph  = New-Object System.Drawing.Font("Microsoft JhengHei UI", 15, [System.Drawing.FontStyle]::Bold)
    Nav         = New-Object System.Drawing.Font("Microsoft JhengHei UI", 9.75, [System.Drawing.FontStyle]::Regular)
    NavActive   = New-Object System.Drawing.Font("Microsoft JhengHei UI", 9.75, [System.Drawing.FontStyle]::Bold)
    Caption     = New-Object System.Drawing.Font("Microsoft JhengHei UI", 8.75, [System.Drawing.FontStyle]::Regular)
    MetricValue = New-Object System.Drawing.Font("Microsoft JhengHei UI", 10.5, [System.Drawing.FontStyle]::Bold)
}

function Get-FastBopomofoIconPath {
    param([string]$PanelRoot)
    if ([string]::IsNullOrWhiteSpace($PanelRoot)) { return $null }
    $parentRoot = Split-Path -Parent $PanelRoot
    if ([string]::IsNullOrWhiteSpace($parentRoot)) { return $null }
    $candidates = @(
        (Join-Path $parentRoot "icon.ico"),
        (Join-Path $parentRoot (Join-Path "pime_module" "icon.ico"))
    )
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            return $candidate
        }
    }
    return $null
}

function New-FastBopomofoBadgeBitmapFromBytes {
    param([byte[]]$IconBytes)
    if (-not $IconBytes -or $IconBytes.Length -lt 22) { return $null }
    $reserved = [BitConverter]::ToUInt16($IconBytes, 0)
    $icoType = [BitConverter]::ToUInt16($IconBytes, 2)
    $entryCount = [BitConverter]::ToUInt16($IconBytes, 4)
    if ($reserved -ne 0 -or $icoType -ne 1 -or $entryCount -eq 0) { return $null }
    if ((6 + (16 * $entryCount)) -gt $IconBytes.Length) { return $null }

    $bestArea = -1
    $bestW = 0
    $bestH = 0
    $bestLen = 0
    $bestOffset = 0
    $bestIsPng = $false
    $pngSig = [byte[]](0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A)

    for ($i = 0; $i -lt $entryCount; $i++) {
        $pos = 6 + ($i * 16)
        $w = [int]$IconBytes[$pos]; if ($w -eq 0) { $w = 256 }
        $h = [int]$IconBytes[$pos + 1]; if ($h -eq 0) { $h = 256 }
        $dataLen = [BitConverter]::ToUInt32($IconBytes, $pos + 8)
        $dataOffset = [BitConverter]::ToUInt32($IconBytes, $pos + 12)
        if ($dataLen -eq 0) { continue }
        if (([uint64]$dataOffset + [uint64]$dataLen) -gt [uint64]$IconBytes.Length) { continue }

        $isPng = $false
        if ($dataLen -ge 8) {
            $isPng = $true
            for ($s = 0; $s -lt 8; $s++) {
                if ($IconBytes[[int]$dataOffset + $s] -ne $pngSig[$s]) {
                    $isPng = $false
                    break
                }
            }
        }

        $area = $w * $h
        # 同尺寸時優先採用 PNG，避免 .NET Framework Icon.ToBitmap 解析差異
        if ($area -gt $bestArea -or ($area -eq $bestArea -and $isPng -and -not $bestIsPng)) {
            $bestArea = $area
            $bestW = $w
            $bestH = $h
            $bestLen = [int]$dataLen
            $bestOffset = [int]$dataOffset
            $bestIsPng = $isPng
        }
    }

    if ($bestArea -le 0 -or $bestLen -le 0) { return $null }

    if ($bestIsPng) {
        $pngStream = $null
        $sourceImage = $null
        $bitmap = $null
        $graphics = $null
        try {
            $pngStream = New-Object System.IO.MemoryStream($IconBytes, $bestOffset, $bestLen, $false)
            $sourceImage = [System.Drawing.Image]::FromStream($pngStream)
            $bitmap = New-Object System.Drawing.Bitmap(
                $sourceImage.Width,
                $sourceImage.Height,
                [System.Drawing.Imaging.PixelFormat]::Format32bppArgb
            )
            $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
            $graphics.CompositingMode = [System.Drawing.Drawing2D.CompositingMode]::SourceCopy
            $graphics.DrawImage($sourceImage, 0, 0, $sourceImage.Width, $sourceImage.Height)
            return $bitmap
        }
        catch {
            if ($bitmap) { try { $bitmap.Dispose() } catch { } }
            return $null
        }
        finally {
            if ($graphics) { try { $graphics.Dispose() } catch { } }
            if ($sourceImage) { try { $sourceImage.Dispose() } catch { } }
            if ($pngStream) { try { $pngStream.Dispose() } catch { } }
        }
    }

    $icoStream = $null
    $sizedIcon = $null
    $rawBitmap = $null
    $bitmap = $null
    $graphics = $null
    try {
        $icoStream = New-Object System.IO.MemoryStream(,$IconBytes)
        $sizedIcon = New-Object System.Drawing.Icon($icoStream, $bestW, $bestH)
        $rawBitmap = $sizedIcon.ToBitmap()
        $bitmap = New-Object System.Drawing.Bitmap(
            $rawBitmap.Width,
            $rawBitmap.Height,
            [System.Drawing.Imaging.PixelFormat]::Format32bppArgb
        )
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        $graphics.CompositingMode = [System.Drawing.Drawing2D.CompositingMode]::SourceCopy
        $graphics.DrawImage($rawBitmap, 0, 0, $rawBitmap.Width, $rawBitmap.Height)
        return $bitmap
    }
    catch {
        if ($bitmap) { try { $bitmap.Dispose() } catch { } }
        return $null
    }
    finally {
        if ($graphics) { try { $graphics.Dispose() } catch { } }
        if ($rawBitmap) { try { $rawBitmap.Dispose() } catch { } }
        if ($sizedIcon) { try { $sizedIcon.Dispose() } catch { } }
        if ($icoStream) { try { $icoStream.Dispose() } catch { } }
    }
}

function New-FastBopomofoShellIcons {
    param([string]$PanelRoot)
    $result = @{
        IconPath   = $null
        FormIcon   = $null
        TrayIcon   = $null
        BadgeImage = $null
    }
    $iconPath = Get-FastBopomofoIconPath -PanelRoot $PanelRoot
    if (-not $iconPath) { return $result }

    $bytes = $null
    $formStream = $null
    $trayStream = $null
    $formIcon = $null
    $trayIcon = $null
    $badgeImage = $null
    try {
        $bytes = [System.IO.File]::ReadAllBytes($iconPath)
        if (-not $bytes -or $bytes.Length -lt 22) { return $result }

        $formStream = New-Object System.IO.MemoryStream(,$bytes)
        $formIcon = New-Object System.Drawing.Icon($formStream)

        try {
            $smallSize = [System.Windows.Forms.SystemInformation]::SmallIconSize
            $trayStream = New-Object System.IO.MemoryStream(,$bytes)
            $trayIcon = New-Object System.Drawing.Icon($trayStream, $smallSize)
        }
        catch {
            if ($trayIcon) { try { $trayIcon.Dispose() } catch { } }
            try { $trayIcon = [System.Drawing.Icon]$formIcon.Clone() } catch { $trayIcon = $null }
        }

        $badgeImage = New-FastBopomofoBadgeBitmapFromBytes -IconBytes $bytes

        $result.IconPath = $iconPath
        $result.FormIcon = $formIcon
        $result.TrayIcon = $trayIcon
        $result.BadgeImage = $badgeImage
    }
    catch {
        if ($badgeImage) { try { $badgeImage.Dispose() } catch { } }
        if ($trayIcon) { try { $trayIcon.Dispose() } catch { } }
        if ($formIcon) { try { $formIcon.Dispose() } catch { } }
        $result.IconPath = $null
        $result.FormIcon = $null
        $result.TrayIcon = $null
        $result.BadgeImage = $null
    }
    finally {
        if ($trayStream) { try { $trayStream.Dispose() } catch { } }
        if ($formStream) { try { $formStream.Dispose() } catch { } }
    }
    return $result
}

function Dispose-ShellFonts {
    foreach ($font in @(
        $script:UiFont,
        $script:MonoFont,
        $script:Fonts.Body,
        $script:Fonts.BodyBold,
        $script:Fonts.Section,
        $script:Fonts.PageTitle,
        $script:Fonts.BrandTitle,
        $script:Fonts.BrandGlyph,
        $script:Fonts.Nav,
        $script:Fonts.NavActive,
        $script:Fonts.Caption,
        $script:Fonts.MetricValue
    )) {
        if ($font) {
            try { $font.Dispose() } catch { }
        }
    }
}

function Get-FastBopomofoVersion {
    param(
        [string]$ModuleRoot,
        [string]$PanelRoot
    )
    $candidates = @()
    if ($ModuleRoot) {
        $candidates += (Join-Path $ModuleRoot "ime.json")
    }
    if ($PanelRoot) {
        $parentRoot = Split-Path -Parent $PanelRoot
        if ($parentRoot) {
            $candidates += (Join-Path $parentRoot (Join-Path "pime_module" "ime.json"))
            $candidates += (Join-Path $parentRoot "ime.json")
        }
    }
    foreach ($imeJsonPath in $candidates) {
        if (Test-Path -LiteralPath $imeJsonPath) {
            try {
                $parsed = [string](Get-Content -LiteralPath $imeJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json).version
                if (-not [string]::IsNullOrWhiteSpace($parsed)) { return $parsed }
            }
            catch { }
        }
    }
    return "0.0.0"
}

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

    $inputMethodOps = New-FastBopomofoInputMethodOps
    $inputMethods = @{
        Ops        = $inputMethodOps
        GetState   = ${function:Get-FastBopomofoInputMethodState}
        SetDefault = ${function:Set-FastBopomofoAsDefaultInputMethod}
        Notify     = $null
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
        IsPimeRunning     = { param($path) @(Get-PimeProcesses -LauncherPath $path).Count -gt 0 }
        CheckUpdate       = ${function:Invoke-FastBopomofoUpdateCheck}
        InputMethods      = $inputMethods
        UiFont            = $script:UiFont
        MonoFont          = $script:MonoFont
        Theme             = $script:Theme
        Fonts             = $script:Fonts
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
    $box.BorderStyle = "FixedSingle"
    $box.BackColor = $script:Theme.CardBg
    $box.ForeColor = $script:Theme.DangerText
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
$appVersion = Get-FastBopomofoVersion -ModuleRoot $context.ModuleRoot -PanelRoot $PSScriptRoot

# 所有會跨事件處理程序與 GetNewClosure 閉包共用的可變狀態與工具參照。
# GetNewClosure 會建立新的動態模組作用域，閉包裡的 $script: 指向那個新模組
# 而不是本檔案，$PSScriptRoot 也會是空字串。集中放在同一個雜湊表參考型別中，
# 單實例喚起、托盤退出與資源釋放才能真正讀寫同一份狀態。
$panelState = @{
    AllowExit          = $false
    TrayHintShown      = $false
    WakeEvent          = $null
    Mutex              = $null
    OwnsMutex          = $false
    PanelRoot          = $PSScriptRoot
    WriteLog           = ${function:Write-FastBopomofoLog}
    SelectedIndex      = 0
    Theme              = $script:Theme
    Fonts              = $script:Fonts
    NavItems           = New-Object System.Collections.Generic.List[object]
    PageHosts          = New-Object System.Collections.Generic.List[object]
    PageMeta           = New-Object System.Collections.Generic.List[object]
    HeaderTitleLabel   = $null
    HeaderSubLabel     = $null
    HeaderBadgeLabel   = $null
    CurrentVersion     = $appVersion
    LayoutUpdating     = $false
    LastWindowState    = [System.Windows.Forms.FormWindowState]::Normal
    BaseSidebarWidth   = 220
    BaseFormSize       = New-Object System.Drawing.Size(1020, 700)
    BaseMinimumSize    = New-Object System.Drawing.Size(800, 560)
    BaseNavRowHeight   = 46
    BaseBrandBadgeSize = 40
    Form               = $null
    IconPath           = $null
    AppIcon            = $null
    TrayIconImage      = $null
    BrandBadgeImage    = $null
    DisposeAssets      = $null
    ShellLayout        = $null
    Sidebar            = $null
    BrandPanel         = $null
    BrandBadge         = $null
    BrandTextStack     = $null
    BrandTitle         = $null
    BrandSub           = $null
    NavScroll          = $null
    NavList            = $null
    SidebarFooter      = $null
    LinksRow           = $null
    RepoUrlCaption     = $null
    VersionLabel       = $null
    ShortcutHint       = $null
    HeaderPanel        = $null
    HeaderTextStack    = $null
    ContentHost        = $null
    SyncLayout         = $null
    FitToWorkingArea   = $null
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
        Dispose-ShellFonts
        return
    }
    & $panelState.WriteLog -Component "control-panel" -Level "INFO" -Message "控制台啟動。" -StateRoot $context.StateRoot

    # 開啟控制台就順手備份一次。使用者會來開控制台，通常正是「要動設定」或
    # 「出事了」的時候——兩者都是最值得先留一份的時機。
    Start-FastBopomofoBackup -ModuleRoot $context.ModuleRoot -StateRoot $context.StateRoot -BackupRoot $context.BackupRoot
}

$disposeShellAssets = {
    $badgeImg = $panelState.BrandBadgeImage
    $panelState.BrandBadgeImage = $null
    if ($badgeImg) {
        try { $badgeImg.Dispose() } catch { }
    }
    $trayImg = $panelState.TrayIconImage
    $panelState.TrayIconImage = $null
    if ($trayImg) {
        try { $trayImg.Dispose() } catch { }
    }
    $appIco = $panelState.AppIcon
    $panelState.AppIcon = $null
    if ($appIco) {
        try { $appIco.Dispose() } catch { }
    }
}.GetNewClosure()
$panelState.DisposeAssets = $disposeShellAssets

$form = New-Object System.Windows.Forms.Form
$form.Text = "極速注音 控制台"
$form.Font = $script:UiFont
$form.StartPosition = "CenterScreen"
$shellIcons = New-FastBopomofoShellIcons -PanelRoot $PSScriptRoot
$panelState.IconPath = $shellIcons.IconPath
$panelState.AppIcon = $shellIcons.FormIcon
$panelState.TrayIconImage = $shellIcons.TrayIcon
$panelState.BrandBadgeImage = $shellIcons.BadgeImage
if ($panelState.AppIcon) {
    $form.Icon = $panelState.AppIcon
}
$form.Add_Disposed(({
    if ($panelState.DisposeAssets) {
        & $panelState.DisposeAssets
    }
}).GetNewClosure())
# 建構期間先關閉自動縮放並暫停排版，待所有控制項就定位後再統一啟用 DPI 縮放，
# 避免建構期 SizeChanged 事件與 WinForms AutoScale 交互觸發造成重複換算。
$form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None
$form.SuspendLayout()
$form.Size = New-Object System.Drawing.Size(1020, 700)
$form.MinimumSize = New-Object System.Drawing.Size(800, 560)
$form.BackColor = $script:Theme.ContentBg
$form.ForeColor = $script:Theme.TextPrimary
$form.KeyPreview = $true
Enable-DoubleBuffer -Control $form

# 外層雙欄框架：左側深墨綠品牌側欄 + 右側暖白內容區
$shellLayout = New-Object System.Windows.Forms.TableLayoutPanel
$shellLayout.Dock = "Fill"
$shellLayout.ColumnCount = 2
$shellLayout.RowCount = 1
$shellLayout.Margin = New-Object System.Windows.Forms.Padding(0)
$shellLayout.Padding = New-Object System.Windows.Forms.Padding(0)
$shellLayout.BackColor = $script:Theme.ContentBg
[void]$shellLayout.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Absolute", 220)))
[void]$shellLayout.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 100)))
[void]$shellLayout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("Percent", 100)))
Enable-DoubleBuffer -Control $shellLayout
$form.Controls.Add($shellLayout)

# --- 左側深墨綠品牌側欄 ----------------------------------------------------
$sidebar = New-Object System.Windows.Forms.TableLayoutPanel
$sidebar.Dock = "Fill"
$sidebar.ColumnCount = 1
$sidebar.RowCount = 4
$sidebar.Margin = New-Object System.Windows.Forms.Padding(0)
$sidebar.Padding = New-Object System.Windows.Forms.Padding(0)
$sidebar.BackColor = $script:Theme.SidebarBg
[void]$sidebar.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 100)))
[void]$sidebar.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))
[void]$sidebar.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("Absolute", 1)))
[void]$sidebar.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("Percent", 100)))
[void]$sidebar.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))
Enable-DoubleBuffer -Control $sidebar
$shellLayout.Controls.Add($sidebar, 0, 0)

# 品牌標頭
$brandPanel = New-Object System.Windows.Forms.TableLayoutPanel
$brandPanel.Dock = "Fill"
$brandPanel.AutoSize = $true
$brandPanel.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
$brandPanel.ColumnCount = 2
$brandPanel.RowCount = 1
$brandPanel.BackColor = $script:Theme.SidebarBg
$brandPanel.Padding = New-Object System.Windows.Forms.Padding(18, 22, 16, 18)
$brandPanel.Margin = New-Object System.Windows.Forms.Padding(0)
[void]$brandPanel.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("AutoSize")))
[void]$brandPanel.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 100)))
[void]$brandPanel.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))

$brandBadge = New-Object System.Windows.Forms.Label
$brandBadge.Text = if ($panelState.BrandBadgeImage) { "" } else { "注" }
$brandBadge.Font = $script:Fonts.BrandGlyph
$brandBadge.ForeColor = $script:Theme.SidebarIndicator
$brandBadge.BackColor = $script:Theme.SidebarBadgeBg
$brandBadge.TextAlign = "MiddleCenter"
$brandBadge.AutoSize = $false
$brandBadge.Size = New-Object System.Drawing.Size(40, 40)
$brandBadge.Margin = New-Object System.Windows.Forms.Padding(0, 2, 12, 0)
Enable-DoubleBuffer -Control $brandBadge
$brandBadge.Add_Paint(({
    param($sender, $eventArgs)
    $g = $eventArgs.Graphics
    $badgeImage = $panelState.BrandBadgeImage
    if ($badgeImage) {
        $prevInterp = $g.InterpolationMode
        $prevSmooth = $g.SmoothingMode
        $prevPixel = $g.PixelOffsetMode
        try {
            $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
            $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
            $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality

            $pad = [Math]::Max(2, [int][Math]::Round([Math]::Min($sender.Width, $sender.Height) * 0.08))
            $availW = [Math]::Max(1, $sender.Width - ($pad * 2))
            $availH = [Math]::Max(1, $sender.Height - ($pad * 2))
            $ratio = [Math]::Min([double]$availW / [double]$badgeImage.Width, [double]$availH / [double]$badgeImage.Height)
            $drawW = [Math]::Max(1, [int][Math]::Round($badgeImage.Width * $ratio))
            $drawH = [Math]::Max(1, [int][Math]::Round($badgeImage.Height * $ratio))
            $drawX = [int][Math]::Floor(($sender.Width - $drawW) / 2.0)
            $drawY = [int][Math]::Floor(($sender.Height - $drawH) / 2.0)
            $g.DrawImage($badgeImage, $drawX, $drawY, $drawW, $drawH)
        }
        finally {
            $g.InterpolationMode = $prevInterp
            $g.SmoothingMode = $prevSmooth
            $g.PixelOffsetMode = $prevPixel
        }
    }
    $borderColor = $panelState.Theme.SidebarIndicator
    $pen = New-Object System.Drawing.Pen($borderColor, 1)
    try {
        $g.DrawRectangle($pen, 0, 0, $sender.Width - 1, $sender.Height - 1)
    }
    finally { $pen.Dispose() }
}).GetNewClosure())

$brandTextStack = New-Object System.Windows.Forms.TableLayoutPanel
$brandTextStack.AutoSize = $true
$brandTextStack.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
$brandTextStack.Dock = "Fill"
$brandTextStack.ColumnCount = 1
$brandTextStack.RowCount = 2
$brandTextStack.Margin = New-Object System.Windows.Forms.Padding(0)
$brandTextStack.Padding = New-Object System.Windows.Forms.Padding(0)
[void]$brandTextStack.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 100)))
[void]$brandTextStack.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))
[void]$brandTextStack.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))

$brandTitle = New-Object System.Windows.Forms.Label
$brandTitle.Text = "極速注音"
$brandTitle.Font = $script:Fonts.BrandTitle
$brandTitle.ForeColor = $script:Theme.SidebarTextActive
$brandTitle.AutoSize = $true
$brandTitle.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 1)

$brandSub = New-Object System.Windows.Forms.Label
$brandSub.Text = "輸入法控制台"
$brandSub.Font = $script:Fonts.Caption
$brandSub.ForeColor = $script:Theme.SidebarMuted
$brandSub.AutoSize = $true
$brandSub.Margin = New-Object System.Windows.Forms.Padding(1, 0, 0, 0)

$brandTextStack.Controls.Add($brandTitle, 0, 0)
$brandTextStack.Controls.Add($brandSub, 0, 1)
$brandPanel.Controls.Add($brandBadge, 0, 0)
$brandPanel.Controls.Add($brandTextStack, 1, 0)
$sidebar.Controls.Add($brandPanel, 0, 0)

# 側欄分隔線
$sidebarDividerTop = New-Object System.Windows.Forms.Panel
$sidebarDividerTop.Dock = "Fill"
$sidebarDividerTop.BackColor = $script:Theme.SidebarDivider
$sidebarDividerTop.Margin = New-Object System.Windows.Forms.Padding(16, 0, 16, 0)
$sidebar.Controls.Add($sidebarDividerTop, 0, 1)

# 側欄導覽清單（支援高 DPI 或多模組時捲動）
$navScroll = New-Object System.Windows.Forms.Panel
$navScroll.Dock = "Fill"
$navScroll.AutoScroll = $true
$navScroll.BackColor = $script:Theme.SidebarBg
$navScroll.Padding = New-Object System.Windows.Forms.Padding(0, 12, 0, 12)
$navScroll.Margin = New-Object System.Windows.Forms.Padding(0)
Enable-DoubleBuffer -Control $navScroll

$navList = New-Object System.Windows.Forms.TableLayoutPanel
$navList.Dock = "Top"
$navList.AutoSize = $true
$navList.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
$navList.ColumnCount = 1
$navList.BackColor = $script:Theme.SidebarBg
$navList.Margin = New-Object System.Windows.Forms.Padding(0)
$navList.Padding = New-Object System.Windows.Forms.Padding(0)
[void]$navList.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 100)))
$navScroll.Controls.Add($navList)
$sidebar.Controls.Add($navScroll, 0, 2)

$toolTip = New-Object System.Windows.Forms.ToolTip

# 側欄頁尾：常駐外部連結（開源專案 / 回報問題）與版本資訊
$repoUrl = "https://github.com/a19901201/FastBopomofo"
$issueUrl = "https://github.com/a19901201/FastBopomofo/issues/new"
$panelState.RepoUrl = $repoUrl
$panelState.IssueUrl = $issueUrl

$openExternalLink = {
    param([string]$url, [string]$label)
    if ([string]::IsNullOrWhiteSpace($url) -or ($url -notmatch '^https://')) {
        & $panelState.WriteLog -Component "control-panel" -Level "WARN" -Message "略過無效外部連結（$label）：$url" -StateRoot $context.StateRoot
        [System.Windows.Forms.MessageBox]::Show(
            "無法開啟「$label」：連結格式無效。`r`n`r`n$url",
            "無法開啟連結",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        ) | Out-Null
        return $false
    }
    try {
        Start-Process -FilePath $url | Out-Null
        return $true
    }
    catch {
        & $panelState.WriteLog -Component "control-panel" -Level "WARN" -Message "開啟外部連結失敗（$label）：$($_.Exception.Message)" -StateRoot $context.StateRoot
        [System.Windows.Forms.MessageBox]::Show(
            "無法開啟「$label」，請手動複製以下網址到瀏覽器：`r`n`r`n$url`r`n`r`n錯誤：$($_.Exception.Message)",
            "無法開啟連結",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        ) | Out-Null
        return $false
    }
}.GetNewClosure()

$sidebarFooter = New-Object System.Windows.Forms.TableLayoutPanel
$sidebarFooter.Dock = "Fill"
$sidebarFooter.AutoSize = $true
$sidebarFooter.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
$sidebarFooter.ColumnCount = 1
$sidebarFooter.RowCount = 5
$sidebarFooter.BackColor = $script:Theme.SidebarBg
$sidebarFooter.Padding = New-Object System.Windows.Forms.Padding(18, 10, 18, 16)
$sidebarFooter.Margin = New-Object System.Windows.Forms.Padding(0)
[void]$sidebarFooter.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 100)))
[void]$sidebarFooter.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("Absolute", 1)))
[void]$sidebarFooter.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))
[void]$sidebarFooter.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))
[void]$sidebarFooter.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))
[void]$sidebarFooter.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))

$sidebarDividerBottom = New-Object System.Windows.Forms.Panel
$sidebarDividerBottom.Dock = "Fill"
$sidebarDividerBottom.BackColor = $script:Theme.SidebarDivider
$sidebarDividerBottom.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 10)

$linksRow = New-Object System.Windows.Forms.FlowLayoutPanel
$linksRow.Dock = "Fill"
$linksRow.AutoSize = $true
$linksRow.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
$linksRow.WrapContents = $true
$linksRow.BackColor = $script:Theme.SidebarBg
$linksRow.Margin = New-Object System.Windows.Forms.Padding(0, 8, 0, 2)
$linksRow.Padding = New-Object System.Windows.Forms.Padding(0)

$newSidebarLink = {
    param([string]$text, [string]$targetUrl, [int]$tabIdx, $stateRef, $openHandler)
    $link = New-Object System.Windows.Forms.LinkLabel
    $link.Text = $text
    $link.Font = $stateRef.Fonts.Body
    $link.LinkColor = $stateRef.Theme.SidebarIndicator
    $link.ActiveLinkColor = $stateRef.Theme.SidebarTextActive
    $link.VisitedLinkColor = $stateRef.Theme.SidebarIndicator
    $link.DisabledLinkColor = $stateRef.Theme.SidebarMuted
    $link.LinkBehavior = [System.Windows.Forms.LinkBehavior]::HoverUnderline
    $link.BackColor = $stateRef.Theme.SidebarBg
    $link.AutoSize = $true
    $link.TabStop = $true
    $link.TabIndex = $tabIdx
    $link.Margin = New-Object System.Windows.Forms.Padding(0, 0, 12, 2)
    $link.Padding = New-Object System.Windows.Forms.Padding(2, 1, 2, 1)
    $link.Cursor = [System.Windows.Forms.Cursors]::Hand
    $link.AccessibleName = $text
    $link.AccessibleDescription = $targetUrl
    $link.Tag = $targetUrl

    $capturedText = $text
    $capturedUrl = $targetUrl
    $capturedState = $stateRef
    $capturedOpen = $openHandler
    $link.Add_LinkClicked({
        param($sender, $eventArgs)
        [void](& $capturedOpen $capturedUrl $capturedText)
    }.GetNewClosure())
    $link.Add_KeyDown({
        param($sender, $eventArgs)
        if ($eventArgs.KeyCode -eq [System.Windows.Forms.Keys]::Space) {
            [void](& $capturedOpen $capturedUrl $capturedText)
            $eventArgs.SuppressKeyPress = $true
            $eventArgs.Handled = $true
        }
    }.GetNewClosure())
    $link.Add_GotFocus({
        param($sender, $eventArgs)
        $sender.BackColor = $capturedState.Theme.SidebarHover
    }.GetNewClosure())
    $link.Add_LostFocus({
        param($sender, $eventArgs)
        $sender.BackColor = $capturedState.Theme.SidebarBg
    }.GetNewClosure())
    $link
}

$repoLink = & $newSidebarLink "開源專案" $repoUrl 100 $panelState $openExternalLink
$issueLink = & $newSidebarLink "回報問題" $issueUrl 101 $panelState $openExternalLink
$toolTip.SetToolTip($repoLink, "開啟開源專案頁面：$repoUrl")
$toolTip.SetToolTip($issueLink, "前往 GitHub 新增問題議題：$issueUrl")
[void]$linksRow.Controls.Add($repoLink)
[void]$linksRow.Controls.Add($issueLink)

$repoUrlCaption = New-Object System.Windows.Forms.Label
$repoUrlCaption.Text = $repoUrl
$repoUrlCaption.Font = $script:Fonts.Caption
$repoUrlCaption.ForeColor = $script:Theme.SidebarMuted
$repoUrlCaption.AutoSize = $true
$repoUrlCaption.Margin = New-Object System.Windows.Forms.Padding(2, 0, 0, 6)

$versionLabel = New-Object System.Windows.Forms.Label
$versionLabel.Text = if ($appVersion -and $appVersion -ne "0.0.0") { "版本 v$appVersion" } else { "本機控制台" }
$versionLabel.Font = $script:Fonts.Caption
$versionLabel.ForeColor = $script:Theme.SidebarText
$versionLabel.AutoSize = $true
$versionLabel.Margin = New-Object System.Windows.Forms.Padding(2, 4, 0, 2)

$shortcutHint = New-Object System.Windows.Forms.Label
$shortcutHint.Text = "Ctrl+1~9 切換頁面 · Ctrl+Tab 輪替"
$shortcutHint.Font = $script:Fonts.Caption
$shortcutHint.ForeColor = $script:Theme.SidebarMuted
$shortcutHint.AutoSize = $true
$shortcutHint.Margin = New-Object System.Windows.Forms.Padding(2, 0, 0, 0)

$sidebarFooter.Controls.Add($sidebarDividerBottom, 0, 0)
$sidebarFooter.Controls.Add($linksRow, 0, 1)
$sidebarFooter.Controls.Add($repoUrlCaption, 0, 2)
$sidebarFooter.Controls.Add($versionLabel, 0, 3)
$sidebarFooter.Controls.Add($shortcutHint, 0, 4)
$sidebar.Controls.Add($sidebarFooter, 0, 3)

# --- 右側暖白內容區 --------------------------------------------------------
$mainArea = New-Object System.Windows.Forms.TableLayoutPanel
$mainArea.Dock = "Fill"
$mainArea.ColumnCount = 1
$mainArea.RowCount = 2
$mainArea.Margin = New-Object System.Windows.Forms.Padding(0)
$mainArea.Padding = New-Object System.Windows.Forms.Padding(0)
$mainArea.BackColor = $script:Theme.ContentBg
[void]$mainArea.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 100)))
[void]$mainArea.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))
[void]$mainArea.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("Percent", 100)))
Enable-DoubleBuffer -Control $mainArea
$shellLayout.Controls.Add($mainArea, 1, 0)

# 頁面標題列
$headerPanel = New-Object System.Windows.Forms.TableLayoutPanel
$headerPanel.Dock = "Fill"
$headerPanel.AutoSize = $true
$headerPanel.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
$headerPanel.ColumnCount = 2
$headerPanel.RowCount = 1
$headerPanel.BackColor = $script:Theme.HeaderBg
$headerPanel.Padding = New-Object System.Windows.Forms.Padding(24, 16, 24, 14)
$headerPanel.Margin = New-Object System.Windows.Forms.Padding(0)
[void]$headerPanel.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 100)))
[void]$headerPanel.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("AutoSize")))
[void]$headerPanel.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))
$headerPanel.Add_Paint(({
    param($sender, $eventArgs)
    $pen = New-Object System.Drawing.Pen($panelState.Theme.HeaderBorder, 1)
    try {
        $eventArgs.Graphics.DrawLine($pen, 0, $sender.Height - 1, $sender.Width, $sender.Height - 1)
    }
    finally { $pen.Dispose() }
}).GetNewClosure())

$headerTextStack = New-Object System.Windows.Forms.TableLayoutPanel
$headerTextStack.AutoSize = $true
$headerTextStack.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
$headerTextStack.Dock = "Fill"
$headerTextStack.ColumnCount = 1
$headerTextStack.RowCount = 2
$headerTextStack.Margin = New-Object System.Windows.Forms.Padding(0)
$headerTextStack.Padding = New-Object System.Windows.Forms.Padding(0)
[void]$headerTextStack.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 100)))
[void]$headerTextStack.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))
[void]$headerTextStack.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("AutoSize")))

$headerTitle = New-Object System.Windows.Forms.Label
$headerTitle.Text = "狀態"
$headerTitle.Font = $script:Fonts.PageTitle
$headerTitle.ForeColor = $script:Theme.TextPrimary
$headerTitle.AutoSize = $true
$headerTitle.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 2)

$headerSub = New-Object System.Windows.Forms.Label
$headerSub.Text = "調整常用輸入偏好，查看運作摘要與診斷細節"
$headerSub.Font = $script:Fonts.Caption
$headerSub.ForeColor = $script:Theme.TextSecondary
$headerSub.AutoSize = $true
$headerSub.Margin = New-Object System.Windows.Forms.Padding(1, 0, 0, 0)

$headerTextStack.Controls.Add($headerTitle, 0, 0)
$headerTextStack.Controls.Add($headerSub, 0, 1)

$headerBadge = New-Object System.Windows.Forms.Label
$headerBadge.Text = ""
$headerBadge.Font = $script:Fonts.Caption
$headerBadge.ForeColor = $script:Theme.Accent
$headerBadge.BackColor = $script:Theme.StatusOkBg
$headerBadge.AutoSize = $true
$headerBadge.Anchor = "Right"
$headerBadge.Padding = New-Object System.Windows.Forms.Padding(10, 4, 10, 4)
$headerBadge.Margin = New-Object System.Windows.Forms.Padding(12, 6, 0, 0)

$headerPanel.Controls.Add($headerTextStack, 0, 0)
$headerPanel.Controls.Add($headerBadge, 1, 0)
$mainArea.Controls.Add($headerPanel, 0, 0)

$panelState.HeaderTitleLabel = $headerTitle
$panelState.HeaderSubLabel = $headerSub
$panelState.HeaderBadgeLabel = $headerBadge

# 內容宿主
$contentHost = New-Object System.Windows.Forms.Panel
$contentHost.Dock = "Fill"
$contentHost.BackColor = $script:Theme.ContentBg
$contentHost.Padding = New-Object System.Windows.Forms.Padding(20, 16, 20, 16)
$contentHost.Margin = New-Object System.Windows.Forms.Padding(0)
Enable-DoubleBuffer -Control $contentHost
$mainArea.Controls.Add($contentHost, 0, 1)

# --- 模組載入與導覽建置 ----------------------------------------------------
$pageDescriptions = @{
    "狀態"       = "調整常用輸入偏好，查看運作摘要與診斷細節"
    "個人詞庫"   = "管理已學習的詞彙與固定候選順序"
    "使用說明"   = "查看操作規則、快速鍵與標點對照"
    "候選字過濾" = "依字頻門檻與例外清單隱藏冷僻字"
    "同步"       = "透過共用資料夾安全合併個人詞庫"
    "按鍵配置"   = "自訂注音符號對應鍵位並驗證配置"
}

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

$selectPage = {
    param([int]$Index)
    $count = $panelState.PageHosts.Count
    if ($count -eq 0) { return }
    if ($Index -lt 0) { $Index = $count - 1 }
    if ($Index -ge $count) { $Index = 0 }
    $panelState.SelectedIndex = $Index

    for ($i = 0; $i -lt $count; $i++) {
        $isActive = ($i -eq $Index)
        $hostControl = $panelState.PageHosts[$i]
        $navItem = $panelState.NavItems[$i]

        $hostControl.Visible = $isActive
        if ($isActive) { $hostControl.BringToFront() }

        if ($isActive) {
            $navItem.Container.BackColor = $panelState.Theme.SidebarActive
            $navItem.Indicator.BackColor = $panelState.Theme.SidebarIndicator
            $navItem.Button.BackColor = $panelState.Theme.SidebarActive
            $navItem.Button.ForeColor = $panelState.Theme.SidebarTextActive
            $navItem.Button.Font = $panelState.Fonts.NavActive
            $navItem.Button.FlatAppearance.MouseOverBackColor = $panelState.Theme.SidebarActive
            $navItem.Button.FlatAppearance.MouseDownBackColor = $panelState.Theme.SidebarActive
        }
        else {
            $navItem.Container.BackColor = $panelState.Theme.SidebarBg
            $navItem.Indicator.BackColor = $panelState.Theme.SidebarBg
            $navItem.Button.BackColor = $panelState.Theme.SidebarBg
            $navItem.Button.ForeColor = $panelState.Theme.SidebarText
            $navItem.Button.Font = $panelState.Fonts.Nav
            $navItem.Button.FlatAppearance.MouseOverBackColor = $panelState.Theme.SidebarHover
            $navItem.Button.FlatAppearance.MouseDownBackColor = $panelState.Theme.SidebarActive
        }
    }

    $meta = $panelState.PageMeta[$Index]
    if ($panelState.HeaderTitleLabel) {
        $panelState.HeaderTitleLabel.Text = [string]$meta.Title
    }
    if ($panelState.HeaderSubLabel) {
        $panelState.HeaderSubLabel.Text = [string]$meta.Subtitle
    }
    if ($panelState.HeaderBadgeLabel) {
        $panelState.HeaderBadgeLabel.Text = "第 $($Index + 1) / $count 頁"
    }
    if ($panelState.SyncLayout) {
        & $panelState.SyncLayout
    }
}.GetNewClosure()

$buildFailures = @()
$pageIndex = 0

foreach ($module in $loaded) {
    $pageHost = New-Object System.Windows.Forms.Panel
    $pageHost.Dock = "Fill"
    $pageHost.BackColor = $script:Theme.ContentBg
    $pageHost.Padding = New-Object System.Windows.Forms.Padding(0)
    $pageHost.Margin = New-Object System.Windows.Forms.Padding(0)
    $pageHost.Visible = $false
    Enable-DoubleBuffer -Control $pageHost

    try {
        $control = & $module.Build $context
        if ($control) { $pageHost.Controls.Add($control) }
        else { throw "Build 沒有回傳控制項。" }
    }
    catch {
        # 建構期的錯誤和載入期一樣，只影響這一個分頁 —— 但必須留下痕跡，
        # 否則分頁標題正常、內容卻是空的，測試與使用者都看不出哪裡壞了。
        $buildFailures += "$($module.Name): $($_.Exception.Message)"
        $pageHost.Controls.Add((New-FastBopomofoErrorPanel `
            -Title "分頁：$($module.Name)" -Detail ($_ | Out-String)))
    }

    $contentHost.Controls.Add($pageHost)

    # 側欄項目列：左側指示條 + 平面全寬按鈕
    $navRow = New-Object System.Windows.Forms.TableLayoutPanel
    $navRow.Dock = "Fill"
    $navRow.ColumnCount = 2
    $navRow.RowCount = 1
    $navRow.BackColor = $script:Theme.SidebarBg
    $navRow.Margin = New-Object System.Windows.Forms.Padding(0, 1, 0, 1)
    $navRow.Padding = New-Object System.Windows.Forms.Padding(0)
    [void]$navRow.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Absolute", 4)))
    [void]$navRow.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 100)))
    [void]$navRow.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("Percent", 100)))

    $indicator = New-Object System.Windows.Forms.Panel
    $indicator.Dock = "Fill"
    $indicator.BackColor = $script:Theme.SidebarBg
    $indicator.Margin = New-Object System.Windows.Forms.Padding(0)

    $navButton = New-Object System.Windows.Forms.Button
    $navButton.Dock = "Fill"
    $navButton.FlatStyle = "Flat"
    $navButton.FlatAppearance.BorderSize = 0
    $navButton.FlatAppearance.BorderColor = $script:Theme.SidebarFocus
    $navButton.FlatAppearance.MouseOverBackColor = $script:Theme.SidebarHover
    $navButton.FlatAppearance.MouseDownBackColor = $script:Theme.SidebarActive
    $navButton.BackColor = $script:Theme.SidebarBg
    $navButton.ForeColor = $script:Theme.SidebarText
    $navButton.Font = $script:Fonts.Nav
    $navButton.Text = $module.Name
    $navButton.TextAlign = "MiddleLeft"
    $navButton.Padding = New-Object System.Windows.Forms.Padding(16, 0, 10, 0)
    $navButton.Margin = New-Object System.Windows.Forms.Padding(0)
    $navButton.Cursor = [System.Windows.Forms.Cursors]::Hand
    $navButton.UseMnemonic = $false
    $navButton.TabStop = $true
    $navButton.TabIndex = $pageIndex
    $navButton.Tag = $pageIndex
    $navButton.AccessibleName = $module.Name

    if ($pageIndex -lt 9) {
        $toolTip.SetToolTip($navButton, "$($module.Name)（Ctrl+$($pageIndex + 1)）")
    }
    else {
        $toolTip.SetToolTip($navButton, $module.Name)
    }

    $capturedIndex = $pageIndex
    $navButton.Add_Click({
        & $selectPage $capturedIndex
    }.GetNewClosure())
    $navButton.Add_GotFocus({
        param($sender, $eventArgs)
        $sender.FlatAppearance.BorderSize = 1
    }.GetNewClosure())
    $navButton.Add_LostFocus({
        param($sender, $eventArgs)
        $sender.FlatAppearance.BorderSize = 0
    }.GetNewClosure())
    $navButton.Add_KeyDown({
        param($sender, $eventArgs)
        $count = $panelState.NavItems.Count
        if ($count -le 0) { return }
        if ($eventArgs.KeyCode -eq [System.Windows.Forms.Keys]::Down) {
            $next = ($capturedIndex + 1) % $count
            & $selectPage $next
            $panelState.NavItems[$next].Button.Focus() | Out-Null
            $eventArgs.Handled = $true
        }
        elseif ($eventArgs.KeyCode -eq [System.Windows.Forms.Keys]::Up) {
            $prev = ($capturedIndex - 1 + $count) % $count
            & $selectPage $prev
            $panelState.NavItems[$prev].Button.Focus() | Out-Null
            $eventArgs.Handled = $true
        }
    }.GetNewClosure())

    $navRow.Controls.Add($indicator, 0, 0)
    $navRow.Controls.Add($navButton, 1, 0)
    $navList.RowCount = $pageIndex + 1
    [void]$navList.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("Absolute", 46)))
    $navList.Controls.Add($navRow, 0, $pageIndex)

    $subtitle = if ($module.Name -like "*（載入失敗）*") {
        "此模組未能正常載入，其餘分頁不受影響"
    }
    elseif ($pageDescriptions.ContainsKey($module.Name)) {
        $pageDescriptions[$module.Name]
    }
    else {
        "管理極速注音相關設定"
    }

    $panelState.NavItems.Add([pscustomobject]@{
        Container = $navRow
        Indicator = $indicator
        Button    = $navButton
    })
    $panelState.PageHosts.Add($pageHost)
    $panelState.PageMeta.Add([pscustomobject]@{
        Title    = $module.Name
        Subtitle = $subtitle
    })

    $pageIndex++
}

$panelState.Form = $form
$panelState.ShellLayout = $shellLayout
$panelState.Sidebar = $sidebar
$panelState.BrandPanel = $brandPanel
$panelState.BrandBadge = $brandBadge
$panelState.BrandTextStack = $brandTextStack
$panelState.BrandTitle = $brandTitle
$panelState.BrandSub = $brandSub
$panelState.NavScroll = $navScroll
$panelState.NavList = $navList
$panelState.SidebarFooter = $sidebarFooter
$panelState.LinksRow = $linksRow
$panelState.RepoUrlCaption = $repoUrlCaption
$panelState.VersionLabel = $versionLabel
$panelState.ShortcutHint = $shortcutHint
$panelState.HeaderPanel = $headerPanel
$panelState.HeaderTextStack = $headerTextStack
$panelState.ContentHost = $contentHost

$measureFlowHeight = {
    param([System.Windows.Forms.FlowLayoutPanel]$flow, [int]$maxWidth)
    if (-not $flow -or $maxWidth -le 0) { return 0 }
    $innerW = $maxWidth - $flow.Padding.Horizontal
    if ($innerW -lt 40) { $innerW = 40 }
    $x = 0
    $y = 0
    $rowH = 0
    foreach ($ctrl in $flow.Controls) {
        if (-not $ctrl.Visible) { continue }
        $w = [Math]::Max($ctrl.Width, $ctrl.PreferredSize.Width) + $ctrl.Margin.Horizontal
        $h = [Math]::Max($ctrl.Height, $ctrl.PreferredSize.Height) + $ctrl.Margin.Vertical
        if ($x -gt 0 -and ($x + $w) -gt $innerW) {
            $y += $rowH
            $x = 0
            $rowH = 0
        }
        $x += $w
        if ($h -gt $rowH) { $rowH = $h }
    }
    $total = $y + $rowH + $flow.Padding.Vertical
    $pref = $flow.GetPreferredSize((New-Object System.Drawing.Size($maxWidth, 0)))
    return [Math]::Max($total, $pref.Height)
}

$fitFormToWorkingArea = {
    $targetForm = $panelState.Form
    if (-not $targetForm -or $targetForm.IsDisposed) { return }
    if ($targetForm.WindowState -eq [System.Windows.Forms.FormWindowState]::Minimized) { return }
    $workArea = [System.Windows.Forms.Screen]::FromControl($targetForm).WorkingArea
    if ($workArea.Width -le 0 -or $workArea.Height -le 0) { return }

    $maxAllowedW = [Math]::Max(480, $workArea.Width - 20)
    $maxAllowedH = [Math]::Max(360, $workArea.Height - 20)

    # 只夾限 MinimumSize 避免高 DPI 或小螢幕筆電撐爆工作區，不主動累乘縮放。
    $minW = [Math]::Min($targetForm.MinimumSize.Width, $maxAllowedW)
    $minH = [Math]::Min($targetForm.MinimumSize.Height, $maxAllowedH)
    if ($minW -ne $targetForm.MinimumSize.Width -or $minH -ne $targetForm.MinimumSize.Height) {
        $targetForm.MinimumSize = New-Object System.Drawing.Size($minW, $minH)
    }

    if ($targetForm.WindowState -eq [System.Windows.Forms.FormWindowState]::Normal) {
        $newW = [Math]::Min($targetForm.Width, $maxAllowedW)
        $newH = [Math]::Min($targetForm.Height, $maxAllowedH)
        if ($newW -ne $targetForm.Width -or $newH -ne $targetForm.Height) {
            $targetForm.Size = New-Object System.Drawing.Size($newW, $newH)
        }
        $newX = $targetForm.Left
        $newY = $targetForm.Top
        if ($newX -ge -1000 -and $newY -ge -1000) {
            if ($newX + $targetForm.Width -gt $workArea.Right) {
                $newX = [Math]::Max($workArea.Left, $workArea.Right - $targetForm.Width)
            }
            if ($newY + $targetForm.Height -gt $workArea.Bottom) {
                $newY = [Math]::Max($workArea.Top, $workArea.Bottom - $targetForm.Height)
            }
            if ($newX -lt $workArea.Left) { $newX = $workArea.Left }
            if ($newY -lt $workArea.Top) { $newY = $workArea.Top }
            if ($newX -ne $targetForm.Left -or $newY -ne $targetForm.Top) {
                $targetForm.Location = New-Object System.Drawing.Point($newX, $newY)
            }
        }
    }
}.GetNewClosure()

$syncShellLayout = {
    if ($panelState.LayoutUpdating) { return }
    $targetForm = $panelState.Form
    if (-not $targetForm -or $targetForm.IsDisposed) { return }
    if ($targetForm.WindowState -eq [System.Windows.Forms.FormWindowState]::Minimized) { return }
    if ($targetForm.ClientSize.Width -le 0 -or $targetForm.ClientSize.Height -le 0) { return }

    $panelState.LayoutUpdating = $true
    try {
        $shellRef = $panelState.ShellLayout
        $sideRef = $panelState.Sidebar
        $brandPanelRef = $panelState.BrandPanel
        $brandBadgeRef = $panelState.BrandBadge
        $brandTitleRef = $panelState.BrandTitle
        $brandSubRef = $panelState.BrandSub
        $navListRef = $panelState.NavList
        $footerRef = $panelState.SidebarFooter
        $linksRowRef = $panelState.LinksRow
        $repoCapRef = $panelState.RepoUrlCaption
        $verRef = $panelState.VersionLabel
        $hintRef = $panelState.ShortcutHint
        $headerRef = $panelState.HeaderPanel
        $hdrTitleRef = $panelState.HeaderTitleLabel
        $hdrSubRef = $panelState.HeaderSubLabel
        $hdrBadgeRef = $panelState.HeaderBadgeLabel

        # 1. 品牌徽章保持正方形並跟隨字體高度（不縮小 WinForms 已縮放的尺寸）
        $badgeSize = [Math]::Max($panelState.BaseBrandBadgeSize, [int][Math]::Ceiling($brandBadgeRef.Font.Height * 1.45))
        $targetBadge = [Math]::Max($badgeSize, [Math]::Max($brandBadgeRef.Width, $brandBadgeRef.Height))
        if ($brandBadgeRef.Width -ne $targetBadge -or $brandBadgeRef.Height -ne $targetBadge) {
            $brandBadgeRef.Size = New-Object System.Drawing.Size($targetBadge, $targetBadge)
        }

        # 2. 計算側欄實際最小所需寬度（以實測文字寬度為準，不累乘 DPI）
        $brandTextW = [Math]::Max(
            [System.Windows.Forms.TextRenderer]::MeasureText($brandTitleRef.Text, $brandTitleRef.Font).Width,
            [System.Windows.Forms.TextRenderer]::MeasureText($brandSubRef.Text, $brandSubRef.Font).Width
        )
        $neededSideW = $brandBadgeRef.Width + $brandBadgeRef.Margin.Horizontal + $brandTextW + $brandPanelRef.Padding.Horizontal + 8
        $navActiveFont = $panelState.Fonts.NavActive
        foreach ($item in $panelState.NavItems) {
            $btn = $item.Button
            $textW = [System.Windows.Forms.TextRenderer]::MeasureText($btn.Text, $navActiveFont).Width
            $rowNeed = 4 + $btn.Padding.Horizontal + $textW + 12
            if ($rowNeed -gt $neededSideW) { $neededSideW = $rowNeed }
        }
        foreach ($lk in $linksRowRef.Controls) {
            if ($lk -is [System.Windows.Forms.Control]) {
                $lkNeed = [System.Windows.Forms.TextRenderer]::MeasureText($lk.Text, $lk.Font).Width + $lk.Padding.Horizontal + $lk.Margin.Horizontal + $footerRef.Padding.Horizontal + 6
                if ($lkNeed -gt $neededSideW) { $neededSideW = $lkNeed }
            }
        }
        $scaleX = 1.0
        if ($targetForm.CurrentAutoScaleDimensions.Width -gt 0) {
            $scaleX = [Math]::Max(1.0, [double]$targetForm.CurrentAutoScaleDimensions.Width / 96.0)
        }
        $baseScaledSideW = [int][Math]::Round($panelState.BaseSidebarWidth * $scaleX)
        $currentSideW = [int][Math]::Round($shellRef.ColumnStyles[0].Width)
        $maxSideW = [Math]::Max(180, [int][Math]::Floor($targetForm.ClientSize.Width * 0.42))
        $targetSideW = [Math]::Max($baseScaledSideW, $neededSideW)
        if ($currentSideW -gt $targetSideW -and $currentSideW -le $maxSideW) {
            # 保留外層 Scale() 已等比放大的側欄寬度，但絕不超過上限
            $targetSideW = $currentSideW
        }
        if ($targetSideW -gt $maxSideW) { $targetSideW = $maxSideW }
        if ($targetSideW -lt $neededSideW -and $neededSideW -lt ($targetForm.ClientSize.Width - 260)) {
            $targetSideW = $neededSideW
        }
        if ([Math]::Abs($shellRef.ColumnStyles[0].Width - $targetSideW) -gt 1) {
            $shellRef.ColumnStyles[0].Width = [float]$targetSideW
        }

        # 3. 導覽列高度依字體實測高度動態保護，不裁字
        $targetRowH = [Math]::Max(40, [int][Math]::Ceiling($navActiveFont.Height + 22))
        for ($ri = 0; $ri -lt $navListRef.RowStyles.Count; $ri++) {
            $rs = $navListRef.RowStyles[$ri]
            $currRowH = if ($rs.SizeType -eq [System.Windows.Forms.SizeType]::Absolute) { $rs.Height } else { 0 }
            if ($currRowH -lt $targetRowH) {
                $rs.SizeType = [System.Windows.Forms.SizeType]::Absolute
                $rs.Height = [float]$targetRowH
            }
        }

        # 4. 側欄頁尾換行寬度與連結列高度（以實際側欄寬度為準，零截斷）
        $sideInnerBase = if ($footerRef.ClientSize.Width -gt 0) { $footerRef.ClientSize.Width } else { $targetSideW }
        $footerInnerW = $sideInnerBase - $footerRef.Padding.Horizontal
        if ($footerInnerW -lt 100) { $footerInnerW = 100 }

        $linksAvailW = [Math]::Max(80, $footerInnerW - $linksRowRef.Margin.Horizontal)
        $linksRowRef.MaximumSize = New-Object System.Drawing.Size($linksAvailW, 0)
        $linksNeedH = & $measureFlowHeight $linksRowRef $linksAvailW
        if ($linksNeedH -lt 22) { $linksNeedH = 22 }
        if ($footerRef.RowStyles.Count -gt 1) {
            $rsLinks = $footerRef.RowStyles[1]
            $wantH = $linksNeedH + $linksRowRef.Margin.Vertical
            if ($rsLinks.SizeType -ne [System.Windows.Forms.SizeType]::Absolute -or [Math]::Abs($rsLinks.Height - $wantH) -gt 1) {
                $rsLinks.SizeType = [System.Windows.Forms.SizeType]::Absolute
                $rsLinks.Height = [float]$wantH
            }
        }

        $capAvailW = [Math]::Max(80, $footerInnerW - $repoCapRef.Margin.Horizontal - 2)
        $repoCapRef.MaximumSize = New-Object System.Drawing.Size($capAvailW, 0)

        $verAvailW = [Math]::Max(80, $footerInnerW - $verRef.Margin.Horizontal - 2)
        $verRef.MaximumSize = New-Object System.Drawing.Size($verAvailW, 0)

        $hintAvailW = [Math]::Max(80, $footerInnerW - $hintRef.Margin.Horizontal - 2)
        $hintRef.MaximumSize = New-Object System.Drawing.Size($hintAvailW, 0)

        # 5. 右側頁面標題列換行寬度，確保頁碼徽章永遠完整留在右側
        $headerBaseW = if ($headerRef.ClientSize.Width -gt 0) { $headerRef.ClientSize.Width } else { $targetForm.ClientSize.Width - $targetSideW }
        $badgeReserve = 0
        if ($hdrBadgeRef -and $hdrBadgeRef.Visible) {
            $badgeTextW = [System.Windows.Forms.TextRenderer]::MeasureText($hdrBadgeRef.Text, $hdrBadgeRef.Font).Width
            $badgeReserve = [Math]::Max($hdrBadgeRef.Width, $badgeTextW + $hdrBadgeRef.Padding.Horizontal + 4) + $hdrBadgeRef.Margin.Horizontal
        }
        $hdrAvailW = $headerBaseW - $headerRef.Padding.Horizontal - $badgeReserve - 8
        if ($hdrAvailW -lt 120) { $hdrAvailW = 120 }
        if ($hdrTitleRef) {
            $hdrTitleRef.MaximumSize = New-Object System.Drawing.Size($hdrAvailW, 0)
        }
        if ($hdrSubRef) {
            $hdrSubRef.MaximumSize = New-Object System.Drawing.Size($hdrAvailW, 0)
        }

        $footerRef.PerformLayout()
        $headerRef.PerformLayout()
        $sideRef.PerformLayout()
    }
    finally {
        $panelState.LayoutUpdating = $false
    }
}.GetNewClosure()

$panelState.SyncLayout = $syncShellLayout
$panelState.FitToWorkingArea = $fitFormToWorkingArea

$form.Add_Load(({
    & $panelState.FitToWorkingArea
    & $panelState.SyncLayout
    $panelState.LastWindowState = $panelState.Form.WindowState
}).GetNewClosure())

$form.Add_SizeChanged(({
    $targetForm = $panelState.Form
    if (-not $targetForm -or $targetForm.IsDisposed) { return }
    if ($targetForm.WindowState -eq [System.Windows.Forms.FormWindowState]::Minimized) {
        $panelState.LastWindowState = [System.Windows.Forms.FormWindowState]::Minimized
        return
    }
    $wasMinOrMax = ($panelState.LastWindowState -ne $targetForm.WindowState)
    $panelState.LastWindowState = $targetForm.WindowState
    if ($wasMinOrMax -and $targetForm.WindowState -eq [System.Windows.Forms.FormWindowState]::Normal) {
        & $panelState.FitToWorkingArea
    }
    & $panelState.SyncLayout
}).GetNewClosure())

$sidebar.Add_SizeChanged($syncShellLayout)
$headerPanel.Add_SizeChanged($syncShellLayout)

if ($form.GetType().GetEvent("DpiChanged")) {
    $form.Add_DpiChanged(({
        & $panelState.FitToWorkingArea
        & $panelState.SyncLayout
    }).GetNewClosure())
}

if ($panelState.PageHosts.Count -eq 0) {
    $emptyHost = New-Object System.Windows.Forms.Panel
    $emptyHost.Dock = "Fill"
    $emptyHost.Controls.Add((New-FastBopomofoErrorPanel `
        -Title "找不到任何模組" -Detail "預期位置：$moduleDirectory"))
    $contentHost.Controls.Add($emptyHost)
    $panelState.PageHosts.Add($emptyHost)
    $panelState.PageMeta.Add([pscustomobject]@{
        Title    = "沒有模組"
        Subtitle = "請確認控制面板 modules 資料夾是否完整"
    })
    $headerTitle.Text = "沒有模組"
    $headerSub.Text = "請確認控制面板 modules 資料夾是否完整"
    $headerBadge.Text = "0 頁"
}
else {
    & $selectPage 0
}

# 全部控制項與分頁就緒後，才統一設定 96 DPI 基準與啟用 DPI 自動縮放並恢復排版。
$form.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
$form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
$form.ResumeLayout($false)
$form.PerformLayout()
& $syncShellLayout

# 全域鍵盤導覽：Ctrl+Tab / Ctrl+Shift+Tab / Ctrl+PageUp/PageDown / Ctrl+1..9
$form.Add_KeyDown({
    param($sender, $eventArgs)
    $count = $panelState.PageHosts.Count
    if ($count -eq 0 -or -not $eventArgs.Control -or $eventArgs.Alt) { return }

    if ($eventArgs.KeyCode -eq [System.Windows.Forms.Keys]::Tab) {
        $step = if ($eventArgs.Shift) { -1 } else { 1 }
        & $selectPage ($panelState.SelectedIndex + $step)
        $eventArgs.SuppressKeyPress = $true
        $eventArgs.Handled = $true
        return
    }
    if ($eventArgs.KeyCode -eq [System.Windows.Forms.Keys]::PageDown) {
        & $selectPage ($panelState.SelectedIndex + 1)
        $eventArgs.SuppressKeyPress = $true
        $eventArgs.Handled = $true
        return
    }
    if ($eventArgs.KeyCode -eq [System.Windows.Forms.Keys]::PageUp) {
        & $selectPage ($panelState.SelectedIndex - 1)
        $eventArgs.SuppressKeyPress = $true
        $eventArgs.Handled = $true
        return
    }

    $code = [int]$eventArgs.KeyCode
    if ($code -ge [int][System.Windows.Forms.Keys]::D1 -and $code -le [int][System.Windows.Forms.Keys]::D9) {
        $target = $code - [int][System.Windows.Forms.Keys]::D1
        if ($target -lt $count) {
            & $selectPage $target
            $eventArgs.SuppressKeyPress = $true
            $eventArgs.Handled = $true
        }
    }
}.GetNewClosure())

if ($NoShow) {
    Write-Output "modules=$($loaded.Count)"
    foreach ($module in $loaded) { Write-Output "  $($module.Order)`t$($module.Name)" }
    Write-Output "buildFailures=$($buildFailures.Count)"
    foreach ($failure in $buildFailures) { Write-Output "  建構失敗 $failure" }
    $toolTip.Dispose()
    try { $form.Icon = $null } catch { }
    $form.Dispose()
    & $panelState.DisposeAssets
    Dispose-ShellFonts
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
$trayIcon.Icon = if ($panelState.TrayIconImage) {
    $panelState.TrayIconImage
}
elseif ($panelState.AppIcon) {
    $panelState.AppIcon
}
else {
    [System.Drawing.SystemIcons]::Application
}
$trayIcon.Text = "極速注音 控制台"
$trayIcon.ContextMenuStrip = $trayMenu
$trayIcon.Visible = $true

$openItem.Add_Click($showWindow)
$trayIcon.Add_DoubleClick($showWindow)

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

try {
    [void][System.Windows.Forms.Application]::Run($form)
}
finally {
    & $panelState.WriteLog -Component "control-panel" -Level "INFO" -Message "控制台已結束。" -StateRoot $context.StateRoot
    try { $wakeTimer.Stop(); $wakeTimer.Dispose() } catch { }
    try { $trayIcon.Visible = $false; $trayIcon.Icon = $null; $trayIcon.Dispose() } catch { }
    try { $trayMenu.Dispose() } catch { }
    try { $toolTip.Dispose() } catch { }
    try { $form.Icon = $null } catch { }
    $form.Dispose()
    & $panelState.DisposeAssets
    Dispose-ShellFonts
    if ($panelState.WakeEvent) { try { $panelState.WakeEvent.Dispose() } catch { } }
    if ($panelState.Mutex) {
        if ($panelState.OwnsMutex) {
            try { $panelState.Mutex.ReleaseMutex() } catch { }
        }
        try { $panelState.Mutex.Dispose() } catch { }
    }
}
