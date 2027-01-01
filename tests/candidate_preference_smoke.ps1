$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$desktop = Join-Path $root 'control_panel/launch_fast_bopomofo.ps1'
$diagnostic = Join-Path $root 'native_ui/diagnostics/toggle_candidate_ui.ps1'
# Load only the preference reader, never the launcher or restart logic.
$ast = [Management.Automation.Language.Parser]::ParseFile($desktop, [ref]$null, [ref]$null)
$reader = $ast.Find({param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-CandidateUiEnabled'}, $true)
. ([scriptblock]::Create($reader.Extent.Text))
$original = $env:APPDATA
$temp = Join-Path ([IO.Path]::GetTempPath()) ('candidate-' + [Guid]::NewGuid().ToString('N'))
try {
    $env:APPDATA = $temp
    $dir = [IO.Directory]::CreateDirectory((Join-Path $temp 'FastBopomofo'))
    $file = Join-Path $dir.FullName 'candidate-ui.json'
    foreach ($raw in @('', '{broken', '{}', '{"enabled":1}', '{"enabled":"true"}', '[{"enabled":true}]', '{"enabled":false}', '{"enabled":true}')) {
        if ($raw) { [IO.File]::WriteAllText($file, $raw) }
        $expected = $raw -eq '{"enabled":true}'
        $label = if ($expected) { '啟用' } else { '關閉' }
        if ((Get-CandidateUiEnabled) -ne $expected -or (& $diagnostic -Status)[0] -ne "行程外候選視窗: $label") {
            throw "Unexpected candidate preference: $raw"
        }
    }
} finally {
    $env:APPDATA = $original
    if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force }
}
Write-Output 'PASS: desktop and diagnostic candidate preference'
