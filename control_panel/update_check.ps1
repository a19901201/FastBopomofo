# 自動檢查新版本（預設開啟，可於控制台「狀態」分頁關閉）
#
# 偏好檔：%APPDATA%\FastBopomofo\update-check.json
# 格式：  { "enabled": true, "version": 1 }（UTF-8 無 BOM）

$script:FastBopomofoRepo = "a19901201/FastBopomofo"

function Get-FastBopomofoUpdateCheckEnabled {
    param(
        [string]$Path,
        [bool]$Fallback = $true
    )

    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path)) {
        return $Fallback
    }
    try {
        $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($null -ne $raw.enabled) { return [bool]$raw.enabled }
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
        [string]$StateRoot
    )

    $releasePage = "https://github.com/$Repo/releases"
    $apiUrl = "https://api.github.com/repos/$Repo/releases/latest"
    try {
        [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
        $headers = @{
            "Accept"     = "application/vnd.github+json"
            "User-Agent" = "FastBopomofo-ControlPanel"
        }
        $response = Invoke-RestMethod -Uri $apiUrl -Headers $headers -Method Get -TimeoutSec $TimeoutSec -ErrorAction Stop
        $latestTag = [string]$response.tag_name
        $latestUrl = if ($response.html_url) { [string]$response.html_url } else { $releasePage }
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
            HasUpdate      = $hasUpdate
            CurrentVersion = $CurrentVersion
            LatestVersion  = $latestTag
            ReleaseUrl     = $latestUrl
            Message        = $message
        }
    }
    catch {
        $statusCode = $null
        if ($_.Exception.Response -and $_.Exception.Response.StatusCode) {
            $statusCode = [int]$_.Exception.Response.StatusCode
        }
        $message = if ($statusCode -eq 404) {
            "目前遠端尚未發布正式版本（$Repo）。"
        }
        else {
            "無法檢查更新：$($_.Exception.Message)"
        }
        $level = if ($statusCode -eq 404) { "INFO" } else { "WARN" }
        if (Get-Command Write-FastBopomofoLog -ErrorAction SilentlyContinue) {
            Write-FastBopomofoLog -Component "update-check" -Level $level -Message $message -StateRoot $StateRoot
        }
        return @{
            Ok             = $false
            HasUpdate      = $false
            CurrentVersion = $CurrentVersion
            LatestVersion  = $null
            ReleaseUrl     = $releasePage
            Message        = $message
        }
    }
}
