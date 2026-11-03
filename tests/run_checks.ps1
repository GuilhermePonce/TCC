param(
    [Parameter(Mandatory = $true)][string]$Godot,
    [string]$LogPath = (Join-Path ([IO.Path]::GetTempPath()) ('tcc_checks_' + [guid]::NewGuid().ToString('N') + '.log'))
)
$ErrorActionPreference = 'Stop'
$workspacePath = Split-Path -Parent $PSScriptRoot
$godotPath = (Resolve-Path -LiteralPath $Godot).Path
& $godotPath --headless --path $workspacePath -- --check 2>&1 | Tee-Object -FilePath $LogPath
$engineExit = $LASTEXITCODE
$checkText = Get-Content -LiteralPath $LogPath -Raw
if ($engineExit -ne 0 -or $checkText -match 'SCRIPT ERROR:|(?m)^ERROR:' -or $checkText -notmatch 'Integration checks: \d+; failures: 0;') {
    Write-Output "Verificacao reprovada. Consulte $LogPath"
    exit 1
}
Write-Output "Verificacao aprovada. Log: $LogPath"
exit 0
