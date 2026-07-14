param(
    [string]$CodexHome
)

$ErrorActionPreference = 'Stop'

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$projectPath = Join-Path $scriptDir 'CodexChatTransferWpf\CodexChatTransferWpf.csproj'

if (-not (Test-Path -LiteralPath $projectPath)) {
    throw "WPF project not found: $projectPath"
}

$arguments = @('run', '--project', $projectPath, '--', '--tools-dir', $scriptDir)
if (-not [string]::IsNullOrWhiteSpace($CodexHome)) {
    $arguments += @('--codex-home', $CodexHome)
}

& dotnet @arguments
if ($LASTEXITCODE -ne 0) {
    exit $LASTEXITCODE
}
