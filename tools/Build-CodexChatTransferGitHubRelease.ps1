param(
    [Parameter(Mandatory = $true)]
    [string]$Version,
    [Parameter(Mandatory = $true)]
    [string]$Owner,
    [Parameter(Mandatory = $true)]
    [string]$Repo,
    [string]$TagName,
    [string]$Notes = ''
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($TagName)) {
    $TagName = "v$Version"
}

$toolsRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$projectPath = Join-Path $toolsRoot 'CodexChatTransferWpf\CodexChatTransferWpf.csproj'
$publishRoot = Join-Path $toolsRoot 'CodexChatTransferWpf\publish\win-x64-self-contained'
$releaseRoot = Join-Path $toolsRoot "release-$Version"
$zipPath = Join-Path $releaseRoot "CodexChatTransfer-$Version.zip"
$latestPath = Join-Path $releaseRoot 'latest.json'

New-Item -ItemType Directory -Path $publishRoot -Force | Out-Null
New-Item -ItemType Directory -Path $releaseRoot -Force | Out-Null

dotnet publish $projectPath -c Release -r win-x64 --self-contained true -o $publishRoot --nologo

$stagingRoot = Join-Path $releaseRoot 'package'
if (Test-Path -LiteralPath $stagingRoot) {
    Remove-Item -LiteralPath $stagingRoot -Recurse -Force
}
New-Item -ItemType Directory -Path $stagingRoot -Force | Out-Null

Copy-Item -Force -LiteralPath (Join-Path $publishRoot 'CodexChatTransferWpf.exe') -Destination (Join-Path $stagingRoot 'CodexChatTransfer.exe')
Copy-Item -Force -LiteralPath (Join-Path $toolsRoot 'CodexChatTransfer.Cli.ps1') -Destination (Join-Path $stagingRoot 'CodexChatTransfer.Cli.ps1')
Copy-Item -Force -LiteralPath (Join-Path $toolsRoot 'CodexChatTransfer.psm1') -Destination (Join-Path $stagingRoot 'CodexChatTransfer.psm1')
Copy-Item -Force -LiteralPath (Join-Path $toolsRoot 'CodexChatTransfer.update.example.json') -Destination (Join-Path $stagingRoot 'CodexChatTransfer.update.example.json')

if (Test-Path -LiteralPath $zipPath) {
    Remove-Item -LiteralPath $zipPath -Force
}
Compress-Archive -Path (Join-Path $stagingRoot '*') -DestinationPath $zipPath

$sha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath $zipPath).Hash.ToLowerInvariant()
$downloadUrl = "https://github.com/$Owner/$Repo/releases/download/$TagName/CodexChatTransfer-$Version.zip"
$latest = [pscustomobject]@{
    version = $Version
    url = $downloadUrl
    notes = $Notes
    sha256 = $sha256
}
[System.IO.File]::WriteAllText($latestPath, ($latest | ConvertTo-Json -Depth 5), [System.Text.Encoding]::UTF8)

[pscustomobject]@{
    Version = $Version
    TagName = $TagName
    ZipPath = $zipPath
    LatestJsonPath = $latestPath
    Sha256 = $sha256
    UpdateUrl = "https://github.com/$Owner/$Repo/releases/latest/download/latest.json"
} | Format-List
