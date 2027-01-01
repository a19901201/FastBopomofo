# 一次跑完所有測試。
#
# CI 由 test 彙整並行測試，keys 從內附 PIME 解出 32 位元 Python 執行
# 按鍵、選字及全讀音驗證；本機則直接使用已安裝的 PIME。
#
# 本機仍然要跑：CI 要推上去才會動，而音節邊界、按住不放、上下文學習、詞頻表
# 這些只有那兩支在守，改完 fast_bopomofo_ime.py 當場就該知道有沒有壞。
# 執行順序會先建置 dist\PIME-overlay 再執行 tests\verify_overlay.ps1，且不清專案快取；
# 若建置失敗，會跳過成品驗收與依賴該成品的按鍵測試，避免誤測舊 overlay。
#
#     .\tools\run_all_tests.ps1
#     .\tools\run_all_tests.ps1 -SkipSlow      跳過全讀音稽核
#
# -SkipSlow 是歷史包袱。稽核現在跑 0.8 秒，真正花時間的是按鍵測試（5.7 秒），
# 而那一支不能跳。旗標留著只是為了不讓既有的呼叫壞掉。
[CmdletBinding()]
param(
    [switch]$SkipSlow
)

$ErrorActionPreference = "Continue"
$projectRoot = Split-Path -Parent $PSScriptRoot
Set-Location $projectRoot

$failures = New-Object System.Collections.Generic.List[string]

function Invoke-Step {
    param([string]$Name, [scriptblock]$Body)
    Write-Host ("  {0,-46}" -f $Name) -NoNewline
    $global:LASTEXITCODE = $null
    $stepFailed = $false
    $exitCode = $null
    try {
        $output = & $Body 2>&1 | Out-String
        $exitCode = $global:LASTEXITCODE
    }
    catch {
        $stepFailed = $true
        $output = ($_ | Out-String)
        $exitCode = $global:LASTEXITCODE
    }
    if (-not $stepFailed -and $null -ne $exitCode -and $exitCode -eq 0) {
        Write-Host "PASS"
        return $true
    }
    Write-Host "FAIL"
    $tail = ($output.Trim() -split "`n" | Select-Object -Last 8 | Out-String)
    if ($stepFailed) {
        $failures.Add("$Name (exception)`n$tail")
    }
    else {
        $failures.Add("$Name (exit code: $exitCode)`n$tail")
    }
    return $false
}

Write-Host "`n== 建置與成品驗收 =="
$overlayBuildOk = Invoke-Step "build_pime_overlay.ps1" {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $projectRoot "build_pime_overlay.ps1")
}
if ($overlayBuildOk) {
    Invoke-Step "verify_overlay.ps1" {
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $projectRoot "tests\verify_overlay.ps1")
    } | Out-Null
}
else {
    Write-Host ("  {0,-46}SKIP（建置失敗）" -f "verify_overlay.ps1") -ForegroundColor Yellow
}

Write-Host "`n== 單元測試（64 位元 Python）=="
Invoke-Step "python -m unittest discover -s tests" { python -m unittest discover -s tests } | Out-Null

Write-Host "`n== PowerShell 煙霧測試 =="
$removedSmokeTests = @(
    "native_ui_preference_smoke.ps1",
    "restore_signed_text_service_smoke.ps1"
)
foreach ($script in Get-ChildItem -LiteralPath (Join-Path $projectRoot "tests") -Filter "*_smoke.ps1" -File |
    Where-Object { $removedSmokeTests -notcontains $_.Name } |
    Sort-Object Name) {
    Invoke-Step $script.BaseName {
        # Match Actions: the test runs in a child scope, not as the top-level script.
        $testPath = $script.FullName.Replace("'", "''")
        & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -STA -Command "& '$testPath'"
    }.GetNewClosure() | Out-Null
}

Write-Host "`n== 需要 PIME 32 位元 Python 的（CI 在 keys 工作另外跑）=="
$pythonPath = Join-Path ${env:ProgramFiles(x86)} "PIME\python\python3\python.exe"
if (-not $overlayBuildOk) {
    Write-Host "  建置 dist\PIME-overlay 失敗 —— 跳過按鍵與模擬器測試，避免誤測舊 overlay。" -ForegroundColor Yellow
}
elseif (-not (Test-Path -LiteralPath $pythonPath)) {
    Write-Host "  找不到 $pythonPath —— 這幾支在本機跳過了，只剩 CI 的 keys 工作在守。" -ForegroundColor Yellow
    $failures.Add("PIME 的 32 位元 Python 不存在，本機沒有測到按鍵行為")
}
else {
    Invoke-Step "pime_import_smoke.py" {
        & $pythonPath (Join-Path $projectRoot "tests/pime_import_smoke.py")
    } | Out-Null
    Invoke-Step "pime_adapter_smoke.py" {
        & $pythonPath (Join-Path $projectRoot "tests\pime_adapter_smoke.py")
    } | Out-Null
    Invoke-Step "candidate_navigation_smoke.py" {
        & $pythonPath (Join-Path $projectRoot "tests/candidate_navigation_smoke.py")
    } | Out-Null
    if ($SkipSlow) {
        Write-Host "  pime_all_readings_audit.py                     跳過（-SkipSlow，其實只要 0.8 秒）"
    }
    else {
        Invoke-Step "pime_all_readings_audit.py" {
            & $pythonPath (Join-Path $projectRoot "tests\pime_all_readings_audit.py")
        } | Out-Null
    }
    # 選字模擬器的量尺本身要分辨得出好壞，否則拿它決定排序改版等於沒量。
    Invoke-Step "replay_typing.py --self-test" {
        & $pythonPath (Join-Path $projectRoot "tools\replay_typing.py") --self-test
    } | Out-Null
}

Write-Host ""
if ($failures.Count -eq 0) {
    Write-Host "全部通過。" -ForegroundColor Green
    exit 0
}
Write-Host "$($failures.Count) 項失敗：" -ForegroundColor Red
foreach ($failure in $failures) {
    Write-Host ""
    Write-Host $failure
}
exit 1
