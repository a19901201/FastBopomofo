# Two release defects that only surface in the shipped installer.
#
# 1. NSIS reads a Unicode installer's licence page as the system ANSI codepage
#    unless the file starts with a UTF-8 BOM. Without it the whole page rendered
#    as mojibake, and nothing in the build or the test suite noticed.
# 2. The product version lives in six places. A sweep that only covered
#    ps1/nsi/json/md/yml left THIRD_PARTY_NOTICES.txt announcing an old version
#    on the first page the user ever sees.
$ErrorActionPreference = "Stop"

$projectRoot = Join-Path $PSScriptRoot ".."
$nsiPath = Join-Path $projectRoot "installer\FastBopomofo.nsi"
$nsi = Get-Content -LiteralPath $nsiPath -Raw -Encoding UTF8

function Test-Utf8Bom {
    param([string]$Path)
    $bytes = [IO.File]::ReadAllBytes($Path)
    return $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
}

function Test-PureAscii {
    param([string]$Path)
    foreach ($byte in [IO.File]::ReadAllBytes($Path)) {
        if ($byte -gt 0x7F) { return $false }
    }
    return $true
}

$problems = @()

# --- 1. Licence pages must survive the Unicode installer ---
$isUnicode = $nsi -match '(?m)^\s*Unicode\s+True'
foreach ($match in [regex]::Matches($nsi, 'MUI_PAGE_LICENSE\s+"([^"]+)"')) {
    $relative = $match.Groups[1].Value
    # The NSIS path is relative to installer\.
    $licencePath = [IO.Path]::GetFullPath((Join-Path (Join-Path $projectRoot "installer") $relative))
    $sourceName = [IO.Path]::GetFileName($licencePath)
    $source = Join-Path $projectRoot $sourceName
    # Check the tracked source, not release-staging\: that directory is a build
    # artifact refreshed by build_release.ps1, so a stale copy left over from an
    # earlier build would report a problem that no longer exists in the repo.
    $checkPath = if (Test-Path -LiteralPath $source) { $source }
                 elseif (Test-Path -LiteralPath $licencePath) { $licencePath }
                 else { $null }
    if ($null -eq $checkPath) {
        $problems += "licence page source not found for $relative"
        continue
    }
    if ($isUnicode -and -not (Test-PureAscii $checkPath) -and -not (Test-Utf8Bom $checkPath)) {
        $problems += "$sourceName has non-ASCII text but no UTF-8 BOM; the Unicode installer will render it as mojibake"
    }
}

# --- 2. Dynamic version propagation from pime_module\ime.json ---
$imeJson = Get-Content -LiteralPath (Join-Path $projectRoot "pime_module\ime.json") -Raw -Encoding UTF8 | ConvertFrom-Json
$version = [string]$imeJson.version
if (-not $version -or $version -notmatch '^\d+\.\d+\.\d+$') {
    throw "ime.json has invalid or missing version: '$version'"
}

# NSIS must consume ${PRODUCT_VERSION} rather than hardcoding a release version.
if ($nsi -notmatch 'OutFile\s+"[^"]*FastBopomofo-Setup-\$\{PRODUCT_VERSION\}\.exe"') {
    $problems += "installer\FastBopomofo.nsi OutFile must use `${PRODUCT_VERSION}` dynamically"
}
if ($nsi -notmatch 'VIProductVersion\s+"\$\{PRODUCT_VERSION\}\.0"') {
    $problems += "installer\FastBopomofo.nsi VIProductVersion must use `${PRODUCT_VERSION}.0` dynamically"
}
if ($nsi -match '(?m)^\s*VIProductVersion\s+"?\d+\.\d+\.\d+\.\d+"?') {
    $problems += "installer\FastBopomofo.nsi must not hardcode VIProductVersion"
}

# build_release.ps1 must read ime.json, pass /DPRODUCT_VERSION to NSIS, and build a dynamic filename.
$buildReleasePath = Join-Path $projectRoot "build_release.ps1"
if (-not (Test-Path -LiteralPath $buildReleasePath)) {
    $problems += "missing build_release.ps1"
}
else {
    $buildRelease = Get-Content -LiteralPath $buildReleasePath -Raw -Encoding UTF8
    if ($buildRelease -notmatch 'ime\.json' -or $buildRelease -notmatch 'ConvertFrom-Json' -or $buildRelease -notmatch '\.version') {
        $problems += "build_release.ps1 must read version dynamically from pime_module\ime.json"
    }
    if ($buildRelease -notmatch 'installer[\\/]FastBopomofo\.nsi') {
        $problems += "build_release.ps1 must compile installer\FastBopomofo.nsi"
    }
    if ($buildRelease -notmatch '/DPRODUCT_VERSION=') {
        $problems += "build_release.ps1 must pass /DPRODUCT_VERSION= to makensis"
    }
    if ($buildRelease -notmatch 'FastBopomofo-Setup-\$\{?[A-Za-z_][A-Za-z0-9_]*\}?\.exe') {
        $problems += "build_release.ps1 must derive the installer filename dynamically from the version variable"
    }
    if ($buildRelease -match 'FastBopomofo-Setup-\d+\.\d+\.\d+\.exe') {
        $problems += "build_release.ps1 must not hardcode a version number in the installer filename"
    }
}

# Workflow must derive version dynamically from pime_module/ime.json and pass it to release artifacts.
$workflowPath = Join-Path $projectRoot ".github\workflows\windows.yml"
if (-not (Test-Path -LiteralPath $workflowPath)) {
    $problems += "missing .github\workflows\windows.yml"
}
else {
    $workflow = Get-Content -LiteralPath $workflowPath -Raw -Encoding UTF8
    if ($workflow -notmatch 'pime_module/ime\.json' -or $workflow -notmatch 'ConvertFrom-Json' -or $workflow -notmatch '\.version') {
        $problems += ".github\workflows\windows.yml must read version dynamically from pime_module/ime.json"
    }
    if ($workflow -notmatch [regex]::Escape('FastBopomofo-Setup-${{ steps.version.outputs.version }}.exe')) {
        $problems += ".github\workflows\windows.yml must reference FastBopomofo-Setup-`${{ steps.version.outputs.version }}.exe"
    }
    if ($workflow -notmatch '\./build_release\.ps1') {
        $problems += ".github\workflows\windows.yml must run ./build_release.ps1"
    }
}

# THIRD_PARTY_NOTICES.txt title line carries the current version.
$noticesPath = Join-Path $projectRoot "THIRD_PARTY_NOTICES.txt"
if (-not (Test-Path -LiteralPath $noticesPath)) {
    $problems += "missing THIRD_PARTY_NOTICES.txt"
}
else {
    $noticesFirstLine = Get-Content -LiteralPath $noticesPath -TotalCount 1 -Encoding UTF8
    if ($noticesFirstLine -notmatch [regex]::Escape($version)) {
        $problems += "THIRD_PARTY_NOTICES.txt title line does not carry version $version"
    }
}

# README.md avoids unpublished direct download links, but any mentioned Setup filename must match $version.
$readmePath = Join-Path $projectRoot "README.md"
if (-not (Test-Path -LiteralPath $readmePath)) {
    $problems += "missing README.md"
}
else {
    $readme = Get-Content -LiteralPath $readmePath -Raw -Encoding UTF8
    foreach ($match in [regex]::Matches($readme, 'FastBopomofo-Setup-(\d+\.\d+\.\d+)\.exe')) {
        $mentioned = $match.Groups[1].Value
        if ($mentioned -ne $version) {
            $problems += "README.md mentions stale installer version $mentioned (ime.json says $version)"
        }
    }
}

if ($problems.Count -gt 0) {
    throw ("Release consistency problems:`n  " + ($problems -join "`n  "))
}

Write-Output "PASS: licence pages are BOM-tagged and dynamic version propagation from ime.json ($version) is consistent"
