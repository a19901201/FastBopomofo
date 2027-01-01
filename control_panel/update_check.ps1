# 自動檢查新版本（預設開啟，可於控制台「狀態」分頁關閉）
#
# 偏好檔：%APPDATA%\FastBopomofo\update-check.json
# 格式：  { "enabled": true, "version": 1 }（UTF-8 無 BOM）

$script:FastBopomofoRepo = "a19901201/FastBopomofo"
$script:FastBopomofoReleasesUrl = "https://github.com/a19901201/FastBopomofo/releases"

function Get-FastBopomofoReleasesUrl {
    return $script:FastBopomofoReleasesUrl
}

function Get-FastBopomofoUpdateCheckEnabled {
    param(
        [string]$Path,
        [bool]$Fallback = $true
    )

    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path)) {
        return $Fallback
    }
    try {
        $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($null -ne $raw -and $null -ne $raw.enabled -and ($raw.enabled -is [bool])) {
            return [bool]$raw.enabled
        }
        return $Fallback
    }
    catch {
        return $Fallback
    }
}

function Set-FastBopomofoUpdateCheckEnabled {
    param(
        [string]$Path,
        [bool]$Enabled
    )

    if ([string]::IsNullOrWhiteSpace($Path)) { return }
    $parent = Split-Path -Parent $Path
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $payload = @{ enabled = [bool]$Enabled; version = 1 } | ConvertTo-Json
    [System.IO.File]::WriteAllText($Path, $payload, (New-Object System.Text.UTF8Encoding($false)))
}

function ConvertTo-FastBopomofoVersion {
    param([string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $clean = $Text.Trim()
    if ($clean -match '^v?(\d+)\.(\d+)\.(\d+)') {
        return [version]("{0}.{1}.{2}" -f $Matches[1], $Matches[2], $Matches[3])
    }
    return $null
}

function Compare-FastBopomofoUpdate {
    param(
        [string]$CurrentVersion,
        [string]$LatestTag
    )

    $currentVer = ConvertTo-FastBopomofoVersion -Text $CurrentVersion
    $latestVer = ConvertTo-FastBopomofoVersion -Text $LatestTag
    if ($null -eq $currentVer -or $null -eq $latestVer) {
        return $false
    }
    return ($latestVer -gt $currentVer)
}

function Invoke-FastBopomofoUpdateCheck {
    param(
        [string]$CurrentVersion = "0.0.0",
        [string]$Repo = $script:FastBopomofoRepo,
        [int]$TimeoutSec = 5,
        [string]$StateRoot,
        [string]$PreferencePath,
        [switch]$SkipWhenDisabled
    )

    $releasePage = Get-FastBopomofoReleasesUrl
    if ($SkipWhenDisabled) {
        $effectivePrefPath = $PreferencePath
        if ([string]::IsNullOrWhiteSpace($effectivePrefPath)) {
            $effectiveStateRoot = if (-not [string]::IsNullOrWhiteSpace($StateRoot)) {
                $StateRoot
            }
            elseif (-not [string]::IsNullOrWhiteSpace($env:APPDATA)) {
                Join-Path $env:APPDATA "FastBopomofo"
            }
            else {
                $null
            }
            if ($effectiveStateRoot) {
                $effectivePrefPath = Join-Path $effectiveStateRoot "update-check.json"
            }
        }
        if (-not (Get-FastBopomofoUpdateCheckEnabled -Path $effectivePrefPath -Fallback $true)) {
            $disabledMsg = "自動檢查更新已關閉，略過本次檢查。"
            if (Get-Command Write-FastBopomofoLog -ErrorAction SilentlyContinue) {
                Write-FastBopomofoLog -Component "update-check" -Level "INFO" -Message $disabledMsg -StateRoot $StateRoot
            }
            return @{
                Ok             = $true
                Skipped        = $true
                Reason         = "disabled"
                TimedOut       = $false
                HasUpdate      = $false
                CurrentVersion = $CurrentVersion
                LatestVersion  = $null
                ReleaseUrl     = $releasePage
                Message        = $disabledMsg
            }
        }
    }

    if ($TimeoutSec -lt 1) { $TimeoutSec = 1 }
    $apiUrl = "https://api.github.com/repos/$Repo/releases/latest"
    try {
        try {
            [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
        }
        catch { }
        $headers = @{
            "Accept"     = "application/vnd.github+json"
            "User-Agent" = "FastBopomofo-ControlPanel"
        }
        $response = Invoke-RestMethod -Uri $apiUrl -Headers $headers -Method Get -TimeoutSec $TimeoutSec -ErrorAction Stop
        $latestTag = if ($null -ne $response -and $null -ne $response.tag_name) { ([string]$response.tag_name).Trim() } else { "" }
        if ([string]::IsNullOrWhiteSpace($latestTag)) {
            throw "遠端回應缺少版本標籤。"
        }
        $hasUpdate = Compare-FastBopomofoUpdate -CurrentVersion $CurrentVersion -LatestTag $latestTag

        $message = if ($hasUpdate) {
            "發現新版本 $latestTag（目前版本 $CurrentVersion）。"
        }
        else {
            "目前已是最新版本（目前 $CurrentVersion，遠端 $latestTag）。"
        }

        if (Get-Command Write-FastBopomofoLog -ErrorAction SilentlyContinue) {
            Write-FastBopomofoLog -Component "update-check" -Level "INFO" -Message $message -StateRoot $StateRoot
        }

        return @{
            Ok             = $true
            Skipped        = $false
            Reason         = $null
            TimedOut       = $false
            HasUpdate      = $hasUpdate
            CurrentVersion = $CurrentVersion
            LatestVersion  = $latestTag
            ReleaseUrl     = $releasePage
            Message        = $message
        }
    }
    catch {
        $exception = $_.Exception
        $statusCode = $null
        if ($exception.Response -and $exception.Response.StatusCode) {
            $statusCode = [int]$exception.Response.StatusCode
        }
        $isTimeout = (
            ($exception -is [System.TimeoutException]) -or
            (($exception -is [System.Net.WebException]) -and ($exception.Status -eq [System.Net.WebExceptionStatus]::Timeout))
        )
        $message = if ($isTimeout) {
            "檢查更新逾時（超過 $TimeoutSec 秒）。"
        }
        elseif ($statusCode -eq 404) {
            "目前遠端尚未發布正式版本（$Repo）。"
        }
        else {
            "無法檢查更新：$($exception.Message)"
        }
        $level = if ($statusCode -eq 404) { "INFO" } else { "WARN" }
        if (Get-Command Write-FastBopomofoLog -ErrorAction SilentlyContinue) {
            Write-FastBopomofoLog -Component "update-check" -Level $level -Message $message -StateRoot $StateRoot
        }
        return @{
            Ok             = $false
            Skipped        = $false
            Reason         = if ($isTimeout) { "timeout" } else { "error" }
            TimedOut       = $isTimeout
            HasUpdate      = $false
            CurrentVersion = $CurrentVersion
            LatestVersion  = $null
            ReleaseUrl     = $releasePage
            Message        = $message
        }
    }
}
