# Turns the out-of-process candidate window on or off.
#
# The preference is read once when the input method builds its mirror, because
# reading it during a key event would stall the host application's input
# thread. Applying a change therefore requires restarting PIME, which this
# script does.
param(
    [switch]$On,
    [switch]$Off,
    [switch]$Status
)

$ErrorActionPreference = "Stop"
$configDirectory = Join-Path $env:APPDATA "FastBopomofo"
$configPath = Join-Path $configDirectory "candidate-ui.json"
$launcher = Join-Path ${env:ProgramFiles(x86)} "PIME\PIMELauncher.exe"

function Get-CandidateUiState {
    if (-not (Test-Path -LiteralPath $configPath)) { return $false }
    try {
        $raw = [IO.File]::ReadAllText($configPath, [Text.Encoding]::UTF8)
        if (-not $raw.TrimStart().StartsWith('{')) { return $false }
        $value = $raw | ConvertFrom-Json
        return ($value.enabled -is [bool] -and $value.enabled)
    }
    catch {
        return $false
    }
}

if ($Status -or (-not $On -and -not $Off)) {
    $state = if (Get-CandidateUiState) { "啟用" } else { "關閉" }
    Write-Output "行程外候選視窗: $state"
    Write-Output "偏好檔: $configPath"
    Write-Output ""
    Write-Output "開啟: ./toggle_candidate_ui.ps1 -On"
    Write-Output "關閉: ./toggle_candidate_ui.ps1 -Off"
    return
}

if ($On -and $Off) {
    throw "-On 與 -Off 不可同時使用。"
}

New-Item -ItemType Directory -Path $configDirectory -Force | Out-Null
$json = @{ enabled = [bool]$On; version = 1 } | ConvertTo-Json
[IO.File]::WriteAllText($configPath, $json, [Text.UTF8Encoding]::new($false))
if ($On) {
    Write-Output "已開啟。原廠候選框會縮成定位用的小方塊並被覆蓋。"
    Write-Output "若輔助程式未啟動,系統會自動退回原廠候選框,打字不受影響。"
}
else {
    $expectedHelper = Join-Path (Split-Path -Parent $launcher) "python\input_methods\fast_bopomofo\helper\FastBopomofoCandidateUI.exe"
    if (Test-Path -LiteralPath $expectedHelper) {
        $resolvedHelper = [IO.Path]::GetFullPath($expectedHelper)
        Get-Process FastBopomofoCandidateUI -ErrorAction SilentlyContinue |
            Where-Object {
                $_.Path -and ([IO.Path]::GetFullPath($_.Path) -ieq $resolvedHelper)
            } |
            ForEach-Object { Stop-Process -Id $_.Id -Force }
    }
    Write-Output "已關閉。打字行為回到與此功能不存在時完全相同。"
}

# Restart PIME so the input method rebuilds its mirror with the new preference.
if (Test-Path -LiteralPath $launcher) {
    . (Join-Path $PSScriptRoot '../../control_panel/restart_pime.ps1')
    $result = Restart-Pime -LauncherPath $launcher
    if (-not $result.Success) { throw $result.Message }
    Write-Output $result.Message
}
else {
    Write-Output "找不到 PIMELauncher,請自行重新啟動 PIME 讓設定生效。"
}
