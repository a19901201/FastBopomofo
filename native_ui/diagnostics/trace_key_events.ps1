# Turns the key-callback trace on or off and shows what it captured.
#
# Written for one open question: inside a console window or a remote desktop
# client such as AnyDesk, which callbacks does TSF actually deliver? Two fixes
# for the Chinese/English toggle were built on guesses about that and both were
# wrong, so this measures it instead.
#
# The trace records callback names and whether a key was a modifier. It never
# records what was typed and never leaves this machine.
param(
    [switch]$On,
    [switch]$Off,
    [switch]$Show,
    [switch]$Clear
)

$ErrorActionPreference = "Stop"
$stateRoot = Join-Path $env:APPDATA "FastBopomofo"
$switchPath = Join-Path $stateRoot "keyevent-trace.json"
$logsDir = Join-Path $stateRoot "logs"
$launcher = Join-Path ${env:ProgramFiles(x86)} "PIME\PIMELauncher.exe"

# 共用的重啟工具。它會確認行程真的活著，失敗就明講 —— 這支腳本先前
# 自己 Stop+Start 又不檢查，害使用者的輸入法整個消失卻顯示「已重啟」。
$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path (Join-Path $repoRoot "control_panel") "restart_pime.ps1")

function Get-DailyTraceLogs {
    if (-not (Test-Path -LiteralPath $logsDir -PathType Container)) {
        return @()
    }
    $parsedDate = [DateTime]::MinValue
    return @(
        Get-ChildItem -LiteralPath $logsDir -File |
            Where-Object {
                $_.Name -match '^keyevent-trace-(\d{4}-\d{2}-\d{2})\.log$' -and
                [DateTime]::TryParseExact(
                    $Matches[1],
                    'yyyy-MM-dd',
                    [Globalization.CultureInfo]::InvariantCulture,
                    [Globalization.DateTimeStyles]::None,
                    [ref]$parsedDate
                )
            } |
            Sort-Object Name
    )
}

function Restart-PimeAndReport {
    $result = Restart-Pime -LauncherPath $launcher
    Write-Output $result.Message
}

function Write-Switch([bool]$enabled) {
    New-Item -ItemType Directory -Path $stateRoot -Force | Out-Null
    # UTF-8 without a BOM: the module reads this with json, and a BOM makes
    # that fail silently, which would leave the switch stuck at its default.
    [IO.File]::WriteAllText($switchPath, (@{ enabled = $enabled } | ConvertTo-Json),
        (New-Object Text.UTF8Encoding($false)))
}

if ($On) {
    Write-Switch $true
    Restart-PimeAndReport
    Write-Output ""
    Write-Output "追蹤已開啟。接著請："
    Write-Output "  1. 連進 AnyDesk，在遠端的 CLI 視窗裡短按 Shift 兩三次"
    Write-Output "  2. 再按一次大寫鍵（那個有效，可以當對照）"
    Write-Output "  3. 回來執行： .\trace_key_events.ps1 -Show"
    Write-Output ""
    Write-Output "記錄目錄：$logsDir（每日檔案 keyevent-trace-YYYY-MM-DD.log）"
    Write-Output "測完請執行 -Off 關閉。"
    return
}

if ($Off) {
    Write-Switch $false
    Restart-PimeAndReport
    Write-Output "追蹤已關閉。記錄檔仍保留在 $logsDir"
    return
}

if ($Clear) {
    $logFiles = Get-DailyTraceLogs
    foreach ($file in $logFiles) {
        Remove-Item -LiteralPath $file.FullName -Force
    }
    Write-Output "已清除 $($logFiles.Count) 份每日按鍵記錄檔。"
    return
}

if ($Show -or $true) {
    $state = "關閉"
    if (Test-Path -LiteralPath $switchPath) {
        try {
            $value = Get-Content -LiteralPath $switchPath -Raw | ConvertFrom-Json
            if ($value.enabled) { $state = "開啟" }
        }
        catch { }
    }
    $logFiles = Get-DailyTraceLogs
    Write-Output "追蹤狀態: $state"
    Write-Output "記錄目錄: $logsDir"
    Write-Output ""
    if ($logFiles.Count -eq 0) {
        Write-Output "尚無記錄。先執行 .\trace_key_events.ps1 -On"
        return
    }
    $lines = @(
        $logFiles | ForEach-Object {
            Get-Content -LiteralPath $_.FullName
        }
    )
    Write-Output "每日檔案數: $($logFiles.Count)（最新：$($logFiles[-1].Name)）"
    Write-Output "共 $($lines.Count) 筆，以下是最後 60 筆："
    $lines | Select-Object -Last 60 | ForEach-Object { "  $_" }
    Write-Output ""
    Write-Output "判讀方式："
    Write-Output "  有 filterKeyUp + Shift        => 放開事件有送達，問題在別處"
    Write-Output "  只有 filterKeyDown + Shift    => 放開事件沒來，這就是原因"
    Write-Output "  有 onPreservedKey             => 保留鍵有效"
    Write-Output "  只有 onKeyboardStatusChanged  => 只有大寫鍵那條系統路徑會通"
}
