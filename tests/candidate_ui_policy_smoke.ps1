# Checks the rule that keeps the out-of-process candidate window away from
# anti-cheat protected games.
#
# The window itself never enters another process, but drawing over a protected
# game and synthesising selection keys there is exactly the kind of behaviour
# this redesign exists to avoid. These assertions pin that decision without
# needing any of the games installed.
$ErrorActionPreference = "Stop"

$helper = Join-Path $PSScriptRoot "..\native_ui\helper\bin\x64\FastBopomofoCandidateUI.exe"
$tempHelperRoot = $null

function Get-PolicyVerdict {
    param(
        [string]$HelperPath,
        [string]$ImageName
    )
    # The value must be quoted: real image paths contain spaces, and an
    # unquoted argument would be split before the policy ever sees it.
    $process = Start-Process -FilePath $HelperPath -ArgumentList "--check-policy=`"$ImageName`"" `
        -Wait -PassThru -WindowStyle Hidden
    switch ($process.ExitCode) {
        0 { return "allowed" }
        2 { return "blocked" }
        default { throw "Unexpected policy exit code $($process.ExitCode) for '$ImageName'." }
    }
}

try {
    if (-not (Test-Path -LiteralPath $helper -PathType Leaf)) {
        $buildScript = Join-Path $PSScriptRoot "..\native_ui\helper\build_helper.ps1"
        if (-not (Test-Path -LiteralPath $buildScript -PathType Leaf)) {
            throw "Candidate UI build script is missing: $buildScript"
        }
        $tempBase = [IO.Path]::GetTempPath()
        $tempHelperRoot = Join-Path $tempBase ("FastBopomofoPolicySmoke-" + [Guid]::NewGuid().ToString("N"))
        $helper = (& $buildScript -Architecture x64 -Configuration Release -OutputDirectory $tempHelperRoot |
            Select-Object -Last 1)
        if ($LASTEXITCODE -ne 0 -or -not $helper -or -not (Test-Path -LiteralPath $helper -PathType Leaf)) {
            throw "Failed to build FastBopomofoCandidateUI.exe for policy smoke test."
        }
    }

    $blocked = @(
        "VALORANT-Win64-Shipping.exe",
        "valorant.exe",
        "cs2.exe",
        "r5apex.exe",
        # Path-qualified and mixed case must resolve the same way, because the
        # foreground query returns a full path in whatever case Windows records.
        "C:\Riot Games\VALORANT\live\VALORANT-Win64-Shipping.exe",
        "VaLoRaNt.EXE"
    )
    $allowed = @(
        "notepad.exe",
        "chrome.exe",
        "Code.exe",
        "explorer.exe",
        "C:\Windows\System32\notepad.exe"
    )

    foreach ($name in $blocked) {
        $verdict = Get-PolicyVerdict -HelperPath $helper -ImageName $name
        if ($verdict -ne "blocked") {
            throw "Expected '$name' to be blocked but the policy said $verdict."
        }
    }
    foreach ($name in $allowed) {
        $verdict = Get-PolicyVerdict -HelperPath $helper -ImageName $name
        if ($verdict -ne "allowed") {
            throw "Expected '$name' to be allowed but the policy said $verdict."
        }
    }

    # An unnameable foreground process is the signature of a protected application,
    # so the conservative reading must be to stay out.
    if ((Get-PolicyVerdict -HelperPath $helper -ImageName "") -ne "blocked") {
        throw "An empty process name must be treated as blocked."
    }

    Write-Output "PASS: candidate UI stays out of anti-cheat protected foreground applications"
}
finally {
    if ($tempHelperRoot -and (Test-Path -LiteralPath $tempHelperRoot)) {
        $resolvedTemp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd("\")
        $resolvedTarget = [IO.Path]::GetFullPath($tempHelperRoot).TrimEnd("\")
        if ($resolvedTarget.StartsWith($resolvedTemp + "\", [StringComparison]::OrdinalIgnoreCase)) {
            Remove-Item -LiteralPath $resolvedTarget -Recurse -Force
        }
    }
}
