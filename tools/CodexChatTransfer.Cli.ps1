param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('List', 'Detail', 'PreviewAttachments', 'Export', 'Import')]
    [string]$CommandName,
    [Parameter(Mandatory = $true)]
    [string]$CodexHome,
    [string]$ThreadId,
    [string[]]$ThreadIds = @(),
    [switch]$UseAttachmentSelection,
    [string[]]$IncludedAttachmentPaths = @(),
    [string]$DestinationZip,
    [string]$PackageZip
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
$OutputEncoding = [Console]::OutputEncoding

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $scriptDir 'CodexChatTransfer.psm1') -Force

switch ($CommandName) {
    'List' {
        $entries = @(Get-CodexChatThreadEntries -CodexHome $CodexHome |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_.Id) } |
            Sort-Object UpdatedAt -Descending |
            Select-Object Id, ThreadName, UpdatedAt, CreatedAt, ProjectName, ProjectPath)
        ConvertTo-Json -InputObject $entries -Depth 5
    }
    'Detail' {
        if ([string]::IsNullOrWhiteSpace($ThreadId)) {
            throw 'Thread id is required.'
        }
        Get-CodexChatThreadDetail -CodexHome $CodexHome -ThreadId $ThreadId |
            ConvertTo-Json -Depth 8
    }
    'PreviewAttachments' {
        if (-not $ThreadIds -or $ThreadIds.Count -eq 0) {
            throw 'Select one or more chats first.'
        }
        Get-CodexChatThreadAttachmentEntries -CodexHome $CodexHome -ThreadIds $ThreadIds |
            ConvertTo-Json -Depth 8
    }
    'Export' {
        if (-not $ThreadIds -or $ThreadIds.Count -eq 0) {
            throw 'Select one or more chats to export.'
        }
        if ([string]::IsNullOrWhiteSpace($DestinationZip)) {
            throw 'Destination zip is required.'
        }
        Export-CodexChatThreads -CodexHome $CodexHome -ThreadIds $ThreadIds -DestinationZip $DestinationZip -UseAttachmentSelection:$UseAttachmentSelection -IncludedAttachmentPaths $IncludedAttachmentPaths |
            ConvertTo-Json -Depth 8
    }
    'Import' {
        if ([string]::IsNullOrWhiteSpace($PackageZip)) {
            throw 'Package zip is required.'
        }
        Import-CodexChatThreadPackage -CodexHome $CodexHome -PackageZip $PackageZip |
            ConvertTo-Json -Depth 8
    }
}
