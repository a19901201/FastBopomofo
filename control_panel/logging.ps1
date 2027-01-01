# 統一事件日誌與保留策略（PowerShell 端）
#
# 目的：讓重啟 PIME、控制台錯誤、自動檢查更新與備份等操作都能留下可追查、
# 可直接提供給開發者診斷的紀錄，且絕不記錄使用者輸入的任何文字。
#
# 保留規則：
#   - 存放於 %APPDATA%\FastBopomofo\logs\fastbopomofo-YYYY-MM-DD.log
#   - 自動清理超過 14 天的日誌檔
#   - 整個 logs 目錄超過 20 MB 時，由最舊的檔案開始清理

$script:FastBopomofoLogRetentionDays = 14
$script:FastBopomofoLogMaxTotalBytes = 20 * 1024 * 1024
$script:FastBopomofoLogPrunedDate = $null

function Get-FastBopomofoLogsDir {
    param([string]$StateRoot)

    if ([string]::IsNullOrWhiteSpace($StateRoot)) {
        $StateRoot = Join-Path $env:APPDATA "FastBopomofo"
    }
    return (Join-Path $StateRoot "logs")
}

function Clear-ExpiredFastBopomofoLogs {
    param(
        [string]$LogsDir,
        [int]$RetentionDays = $script:FastBopomofoLogRetentionDays,
        [int64]$MaxTotalBytes = $script:FastBopomofoLogMaxTotalBytes,
        [datetime]$Now = (Get-Date)
    )

    try {
        if ([string]::IsNullOrWhiteSpace($LogsDir) -or -not (Test-Path -LiteralPath $LogsDir)) {
            return 0
        }
        $removed = 0
        $cutoff = $Now.AddDays(-1 * $RetentionDays)
        $files = @(Get-ChildItem -LiteralPath $LogsDir -Filter "*.log" -File -ErrorAction Ignore |
            Where-Object { $_.Name -like "fastbopomofo-*.log" -or $_.Name -like "keyevent-trace-*.log" } |
            Sort-Object LastWriteTimeUtc)

        foreach ($item in $files) {
            if ($item.LastWriteTimeUtc -lt $cutoff.ToUniversalTime()) {
                Remove-Item -LiteralPath $item.FullName -Force -ErrorAction Ignore
                $removed++
            }
        }

        $remaining = @(Get-ChildItem -LiteralPath $LogsDir -Filter "*.log" -File -ErrorAction Ignore |
            Where-Object { $_.Name -like "fastbopomofo-*.log" -or $_.Name -like "keyevent-trace-*.log" } |
            Sort-Object LastWriteTimeUtc)

        [int64]$totalBytes = 0
        foreach ($item in $remaining) { $totalBytes += $item.Length }

        foreach ($item in $remaining) {
            if ($totalBytes -le $MaxTotalBytes) { break }
            $size = $item.Length
            Remove-Item -LiteralPath $item.FullName -Force -ErrorAction Ignore
            $totalBytes -= $size
            $removed++
        }
        return $removed
    }
    catch {
        return 0
    }
}

function Write-FastBopomofoLog {
    param(
        [string]$Message,
        [ValidateSet("INFO", "WARN", "ERROR")]
        [string]$Level = "INFO",
        [string]$Component = "control-panel",
        [string]$StateRoot
    )

    try {
        $logsDir = Get-FastBopomofoLogsDir -StateRoot $StateRoot
        if (-not (Test-Path -LiteralPath $logsDir)) {
            New-Item -ItemType Directory -Path $logsDir -Force -ErrorAction Ignore | Out-Null
        }

        $now = Get-Date
        $today = $now.ToString("yyyy-MM-dd")
        if ($script:FastBopomofoLogPrunedDate -ne $today) {
            $script:FastBopomofoLogPrunedDate = $today
            Clear-ExpiredFastBopomofoLogs -LogsDir $logsDir -Now $now | Out-Null
        }

        $safeMessage = ([string]$Message) -replace "(\r\n|\r|\n)+", " | "
        $line = "{0} [{1}] [{2}] {3}{4}" -f $now.ToString("yyyy-MM-dd HH:mm:ss"), $Level, $Component, $safeMessage, [Environment]::NewLine
        $path = Join-Path $logsDir ("fastbopomofo-" + $today + ".log")
        $encoding = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::AppendAllText($path, $line, $encoding)
    }
    catch {
        # 日誌失敗絕不能影響主流程或使用者打字。
    }
}
