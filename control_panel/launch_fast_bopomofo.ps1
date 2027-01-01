# 桌面捷徑的進入點：把輸入法叫起來，然後打開控制台。
#
# 存在的理由是一次真實的困境：控制台被安裝程式關掉之後，使用者沒有地方可以
# 再打開它。輔助程式由 FastBopomofoCandidateUI.exe 提供，外部候選視窗預設
# 關閉，只有 %APPDATA%\FastBopomofo\candidate-ui.json 明確寫著 JSON 布林值
# {"enabled": true} 時才啟動——沒有啟用就不碰輔助程式，控制台仍然照常打開。
#
# 所以這支腳本不假設任何東西正在跑，缺什麼補什麼，並且照實回報。
[CmdletBinding()]
param(
    # 已經在跑也強制重啟。桌面捷徑預設不帶這個參數：沒壞就不要動它。
    [switch]$Restart,
    # 只做啟動、不開控制台。給測試用。
    [switch]$NoPanel
)

$ErrorActionPreference = "Stop"

$moduleRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot "restart_pime.ps1")

function Get-CandidateUiEnabled {
    # 與 bopomofo_core/candidate_ui_client.py 的 mirror_enabled 同一規則：
    # 只有 enabled 是 JSON 布林值 true 才啟用。檔案不存在、JSON 壞掉、缺鍵或
    # 型別不是布林（例如字串 "true"、數字 1）一律視為關閉。
    $configPath = Join-Path $env:APPDATA (Join-Path "FastBopomofo" "candidate-ui.json")
    if (-not (Test-Path -LiteralPath $configPath)) { return $false }
    try {
        $raw = [IO.File]::ReadAllText($configPath, [Text.Encoding]::UTF8)
        if (-not $raw.TrimStart().StartsWith('{')) { return $false }
        $parsed = $raw | ConvertFrom-Json
        return ($parsed.enabled -is [bool] -and $parsed.enabled)
    }
    catch { return $false }
}

function Get-ProcessesMatchingPath {
    param(
        [string]$ProcessName,
        [string]$ExecutablePath
    )

    if ([string]::IsNullOrWhiteSpace($ProcessName) -or [string]::IsNullOrWhiteSpace($ExecutablePath)) {
        return @()
    }
    $targetPath = [IO.Path]::GetFullPath($ExecutablePath)
    return @(Get-Process -Name $ProcessName -ErrorAction Ignore | Where-Object {
        try {
            if (-not $_.Path) { return $false }
            [string]::Equals(
                [IO.Path]::GetFullPath($_.Path),
                $targetPath,
                [StringComparison]::OrdinalIgnoreCase
            )
        }
        catch {
            $false
        }
    })
}

# PIME 位置：先問登錄檔，再退回預設路徑。跟控制台同一套規則——殘留的登錄鍵會
# 指向已刪除的目錄，所以一律驗證路徑真的存在才採用。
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

$report = New-Object System.Collections.Generic.List[string]

if (-not $pimeRoot) {
    $report.Add("找不到 PIME 安裝位置，無法啟動輸入法。請重新安裝。")
}
else {
    # 1. 文字服務的 DLL。它不見過一次，而症狀極具誤導性：語言列照樣選得到
    #    我們的輸入法，按鍵卻全部退回微軟注音，因為 TSF 建立不了 COM 物件。
    #    先驗它，不然後面全部都是白忙。
    $missing = @()
    foreach ($architecture in @("x86", "x64")) {
        $dll = Join-Path $pimeRoot (Join-Path $architecture "PIMETextService.dll")
        if (-not (Test-Path -LiteralPath $dll)) { $missing += $architecture }
    }
    if ($missing.Count -gt 0) {
        $report.Add("PIMETextService.dll 不見了（$($missing -join '、')）。" +
                    "輸入法會退回系統內建的注音，看起來像我們的在跑其實不是。請重新安裝。")
    }

    # 2. PIMELauncher。
    $launcher = Join-Path $pimeRoot "PIMELauncher.exe"
    $running = Get-ProcessesMatchingPath -ProcessName "PIMELauncher" -ExecutablePath $launcher
    if ($Restart -or $running.Count -eq 0) {
        if (Test-Path -LiteralPath $launcher) {
            # Restart-Pime 會確認行程真的活著才回報成功。不要自己編一句「已啟動」。
            $result = Restart-Pime $launcher
            $report.Add($result.Message)
        }
        else {
            $report.Add("找不到 PIMELauncher.exe。")
        }
    }
    else {
        $report.Add("PIMELauncher 已在執行（PID $($running.Id -join '、')）。")
    }

    # 3. 候選視窗輔助程式：預設關閉，僅在偏好檔明確寫 enabled: true 時才啟動。
    #    僅對本產品安裝路徑下的行程進行檢查與關閉，避免誤殺其他安裝。
    $helper = Join-Path $moduleRoot (Join-Path "helper" "FastBopomofoCandidateUI.exe")
    if (-not (Get-CandidateUiEnabled)) {
        $report.Add("行程外候選視窗未啟用（預設使用 PIME 內建候選框）。")
    }
    elseif (Test-Path -LiteralPath $helper) {
        $helperRunning = Get-ProcessesMatchingPath -ProcessName "FastBopomofoCandidateUI" -ExecutablePath $helper
        if ($Restart -and $helperRunning.Count -gt 0) {
            $helperRunning | Stop-Process -Force -ErrorAction Ignore
            $helperRunning = @()
        }
        if ($helperRunning.Count -eq 0) {
            Start-Process -FilePath $helper | Out-Null
            $report.Add("已啟動候選視窗輔助程式（FastBopomofoCandidateUI.exe）。")
        }
        else {
            $report.Add("候選視窗輔助程式已在執行。")
        }
    }
    else {
        $report.Add("候選視窗已啟用，但找不到輔助程式（FastBopomofoCandidateUI.exe），將維持一般選字流程。")
    }
}

foreach ($line in $report) { Write-Output $line }

if ($NoPanel) { return }

$panel = Join-Path $PSScriptRoot "FastBopomofoControlPanel.ps1"
if (-not (Test-Path -LiteralPath $panel)) {
    Write-Output "找不到控制台腳本。"
    return
}

# 桌面捷徑與 fallback 入口會傳入 -NoPanel，並由無主控台宿主直接以 -STA 啟動控制台，
# 避免這裡再二次 Start-Process powershell.exe 閃出黑框。
# 直接從原始碼執行本腳本時，若已在 STA 直接就地啟動控制台；否則優先交由無主控台的
# pythonw + launch_panel.pyw 啟動 STA 控制台，最後才退回隱藏的 powershell.exe。
if ([Threading.Thread]::CurrentThread.GetApartmentState() -eq "STA") {
    & $panel
    return
}
$pywLauncher = Join-Path $PSScriptRoot "launch_panel.pyw"
$pythonw = if ($pimeRoot) { Join-Path $pimeRoot (Join-Path "python" (Join-Path "python3" "pythonw.exe")) } else { $null }
if ($pythonw -and (Test-Path -LiteralPath $pythonw -PathType Leaf) -and (Test-Path -LiteralPath $pywLauncher -PathType Leaf)) {
    & $pythonw $pywLauncher "panel"
    return
}
$powershell = Join-Path $env:WINDIR (Join-Path "System32" (Join-Path "WindowsPowerShell" (Join-Path "v1.0" "powershell.exe")))
Start-Process -FilePath $powershell -ArgumentList @(
    "-NoProfile", "-ExecutionPolicy", "Bypass", "-STA", "-WindowStyle", "Hidden",
    "-File", ('"' + $panel + '"')
) | Out-Null
