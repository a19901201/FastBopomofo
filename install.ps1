param(
    [switch]$Elevated
)

$ErrorActionPreference = "Stop"
$projectRoot = $PSScriptRoot
$scriptPath = $MyInvocation.MyCommand.Path

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = [Security.Principal.WindowsPrincipal]::new($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $elevatedArguments = @(
        "-NoProfile",
        "-ExecutionPolicy", "Bypass",
        "-File", ('"' + $scriptPath + '"'),
        "-Elevated"
    )
    $process = Start-Process -FilePath "powershell.exe" -Verb RunAs -Wait -PassThru -ArgumentList $elevatedArguments
    if ($process.ExitCode -ne 0) {
        throw "Installation failed with exit code $($process.ExitCode)."
    }

    # Start the candidate-window helper after elevation returns, in the user's
    # own session, so the tray icon and control panel do not run elevated.
    $pimeRoot = $null
    foreach ($registryPath in @("HKLM:\Software\PIME", "HKLM:\Software\WOW6432Node\PIME")) {
        if (Test-Path -LiteralPath $registryPath) {
            $candidate = (Get-Item -LiteralPath $registryPath).GetValue("")
            if ($candidate -and (Test-Path -LiteralPath $candidate)) {
                $pimeRoot = $candidate
                break
            }
        }
    }
    if (-not $pimeRoot) {
        $pimeRoot = Join-Path ${env:ProgramFiles(x86)} "PIME"
    }
    $installedHelper = Join-Path $pimeRoot "python\input_methods\fast_bopomofo\helper\FastBopomofoCandidateUI.exe"
    if (Test-Path -LiteralPath $installedHelper) {
        try {
            Start-Process -FilePath $installedHelper -ErrorAction Stop | Out-Null
        }
        catch {
            Write-Output "Note: could not start the candidate window helper ($($_.Exception.Message))."
        }
    }

    Write-Output "FastBopomofo installation completed."
    exit 0
}

$overlayRoot = Join-Path $projectRoot "dist\PIME-overlay"
$pimeInstaller = Join-Path $projectRoot "vendor\PIME-1.3.0-stable-setup.exe"
$formalInstaller = Join-Path $projectRoot "installer\install.ps1"
foreach ($required in @($pimeInstaller, $formalInstaller)) {
    if (-not (Test-Path -LiteralPath $required)) {
        throw "Required installation file is missing: $required"
    }
}

& (Join-Path $projectRoot "build_pime_overlay.ps1") | Out-Null
if (-not (Test-Path -LiteralPath (Join-Path $overlayRoot "python\input_methods\fast_bopomofo\ime.json"))) {
    throw "The PIME overlay build did not produce the expected fast_bopomofo module."
}

$temporaryRoot = Join-Path $env:TEMP ("FastBopomofo-" + [Guid]::NewGuid().ToString("N"))
$resolvedTemp = [IO.Path]::GetFullPath($env:TEMP).TrimEnd("\")
$resolvedStaging = [IO.Path]::GetFullPath($temporaryRoot).TrimEnd("\")
if (-not $resolvedStaging.StartsWith($resolvedTemp + "\", [StringComparison]::OrdinalIgnoreCase)) {
    throw "Refusing to create staging outside the temporary directory."
}

try {
    New-Item -ItemType Directory -Path $resolvedStaging -Force | Out-Null
    Copy-Item -LiteralPath $overlayRoot -Destination (Join-Path $resolvedStaging "overlay") -Recurse -Force
    Copy-Item -LiteralPath $pimeInstaller -Destination $resolvedStaging -Force
    & $formalInstaller -PayloadRoot $resolvedStaging

    . (Join-Path (Join-Path $projectRoot "tools") "sync_uninstall_entry.ps1")
    $imeJson = Join-Path (Join-Path $projectRoot "pime_module") "ime.json"
    $version = [string]([IO.File]::ReadAllText($imeJson, [Text.Encoding]::UTF8) | ConvertFrom-Json).version
    $installerRoot = Join-Path $projectRoot "installer"
    $uninstallKey = "Microsoft\Windows\CurrentVersion\Uninstall\FastBopomofo"
    $sync = Sync-UninstallEntry -Version $version -RegistryPaths @(
        ("HKLM:\SOFTWARE\WOW6432Node\" + $uninstallKey),
        ("HKLM:\SOFTWARE\" + $uninstallKey)
    ) -PayloadFiles @(
        (Join-Path $installerRoot "install.ps1"),
        (Join-Path $installerRoot "module_transaction.ps1"),
        (Join-Path $installerRoot "uninstall.ps1"),
        (Join-Path $projectRoot "THIRD_PARTY_NOTICES.txt")
    )
    foreach ($key in $sync.Updated) {
        Write-Output "Updated the Apps list entry to $version ($key)."
    }
    foreach ($note in $sync.Skipped) {
        Write-Output "Left an Apps list entry unchanged: $note"
    }
}
finally {
    Set-Location -LiteralPath $env:TEMP
    if (Test-Path -LiteralPath $resolvedStaging) {
        Remove-Item -LiteralPath $resolvedStaging -Recurse -Force
    }
}
