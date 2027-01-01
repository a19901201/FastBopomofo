param([Parameter(Mandatory = $true)][string]$Destination)
$ErrorActionPreference = 'Stop'
$package = Join-Path $PSScriptRoot '../vendor/PIME-2.0.0-beta6-setup.exe'
if ((Get-FileHash -LiteralPath $package).Hash -ne 'C740028CACE796A4EC02D8DA9C5741A9F3DD9604013964D2D41952BE0472A224') {
    throw 'Unexpected PIME installer digest.'
}
if (Test-Path -LiteralPath $Destination) { throw 'Use a fresh directory for the test runtime.' }
$sevenZip = Join-Path $env:ProgramFiles '7-Zip/7z.exe'
& $sevenZip x -y "-o$Destination" $package 'python/python3/*' 'python/keycodes.py' 'python/textService.py'
if ($LASTEXITCODE) { throw 'Failed to extract the PIME runtime.' }
foreach ($item in 'python/keycodes.py','python/textService.py','python/python3/python.exe') {
    if (-not (Test-Path -LiteralPath (Join-Path $Destination $item) -PathType Leaf)) { throw "Missing $item" }
}
& (Join-Path $Destination 'python/python3/python.exe') -c 'import sys; print(sys.version); sys.exit(not (__debug__ and sys.maxsize == 2147483647))'
if ($LASTEXITCODE) { throw 'Expected a working x86 Python with assertions enabled.' }
