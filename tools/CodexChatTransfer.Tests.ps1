$ErrorActionPreference = 'Stop'

$modulePath = Join-Path $PSScriptRoot 'CodexChatTransfer.psm1'
Import-Module $modulePath -Force

function Assert-True {
    param(
        [Parameter(Mandatory = $true)]
        [bool]$Condition,
        [Parameter(Mandatory = $true)]
        [string]$Message
    )

    if (-not $Condition) {
        throw $Message
    }
}

function Initialize-CodexStateDb {
    param(
        [Parameter(Mandatory = $true)]
        [string]$CodexHome,
        [Parameter(Mandatory = $true)]
        [string]$WorkRoot
    )

    $python = Get-Command python -ErrorAction SilentlyContinue
    if (-not $python) {
        $python = Get-Command py -ErrorAction SilentlyContinue
    }
    Assert-True -Condition ([bool]$python) -Message 'Python is required for this test.'

    $dbPath = Join-Path $CodexHome 'state_5.sqlite'
    $createDbScript = Join-Path $WorkRoot "create-db-$([Guid]::NewGuid().ToString('N')).py"
    $createDb = @'
import sqlite3
import sys

con = sqlite3.connect(sys.argv[1])
con.execute("""
create table threads (
    id text primary key,
    rollout_path text,
    created_at integer,
    updated_at integer,
    source text,
    model_provider text,
    cwd text,
    title text,
    sandbox_policy text,
    approval_mode text,
    tokens_used integer,
    has_user_event integer,
    archived integer,
    archived_at integer,
    git_sha text,
    git_branch text,
    git_origin_url text,
    cli_version text,
    first_user_message text,
    agent_nickname text,
    agent_role text,
    memory_mode text,
    model text,
    reasoning_effort text,
    agent_path text,
    created_at_ms integer,
    updated_at_ms integer,
    thread_source text,
    preview text,
    recency_at integer,
    recency_at_ms integer
)
""")
con.commit()
con.close()
'@
    [System.IO.File]::WriteAllText($createDbScript, $createDb, [System.Text.Encoding]::UTF8)
    if ($python.Name -eq 'py.exe') {
        & $python.Source -3 $createDbScript $dbPath
    }
    else {
        & $python.Source $createDbScript $dbPath
    }

    return [pscustomobject]@{
        Python = $python
        DbPath = $dbPath
    }
}

$testRoot = Join-Path ([System.IO.Path]::GetTempPath()) "codex-chat-transfer-test-$([Guid]::NewGuid().ToString('N'))"
$codexHome = Join-Path $testRoot '.codex'
$packageStage = Join-Path $testRoot 'package'
$packageZip = Join-Path $testRoot 'package.zip'

try {
    New-Item -ItemType Directory -Path $testRoot -Force | Out-Null

    $module = Get-Module CodexChatTransfer
    $lockedTextPath = Join-Path $testRoot 'shared-write.txt'
    [System.IO.File]::WriteAllText($lockedTextPath, 'old', [System.Text.Encoding]::UTF8)
    $sharedWriteStream = [System.IO.File]::Open(
        $lockedTextPath,
        [System.IO.FileMode]::Open,
        [System.IO.FileAccess]::ReadWrite,
        [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete)
    try {
        & $module {
            param([string]$Path, [string]$Value)
            Write-CodexUtf8Text -Path $Path -Value $Value
        } $lockedTextPath 'new'
    }
    finally {
        $sharedWriteStream.Dispose()
    }
    $lockedText = [System.IO.File]::ReadAllText($lockedTextPath, [System.Text.Encoding]::UTF8)
    Assert-True -Condition ($lockedText -eq 'new') -Message 'UTF-8 writer could not overwrite a file with a shared writer handle.'

    $utf8FolderBytes = [byte[]](0xE6, 0x96, 0x87, 0xE4, 0xBB, 0xB6)
    $expectedFolder = [System.Text.Encoding]::UTF8.GetString($utf8FolderBytes)
    $latin1MojibakePath = 'C:\Users\Nowsee\Desktop\' + [System.Text.Encoding]::GetEncoding(1252).GetString($utf8FolderBytes)
    $gbkMojibakePath = 'C:\Users\Nowsee\Desktop\' + [System.Text.Encoding]::GetEncoding(936).GetString($utf8FolderBytes)
    $mojibakeCodexHome = Join-Path $testRoot 'mojibake-codex'
    New-Item -ItemType Directory -Path (Join-Path $mojibakeCodexHome 'sessions\2026\07\12') -Force | Out-Null

    $mojibakeThreadId = 'test-thread-mojibake-folder'
    $mojibakeSessionPath = Join-Path $mojibakeCodexHome 'sessions\2026\07\12\rollout-test-thread-mojibake-folder.jsonl'
    $mojibakeSessionLines = @(
        ([pscustomobject]@{
            timestamp = '2026-07-12T00:00:00Z'
            type = 'session_meta'
            payload = [pscustomobject]@{
                id = $mojibakeThreadId
                cwd = $latin1MojibakePath
                timestamp = '2026-07-12T00:00:00Z'
            }
        } | ConvertTo-Json -Compress -Depth 6)
    )
    [System.IO.File]::WriteAllLines($mojibakeSessionPath, $mojibakeSessionLines, [System.Text.Encoding]::UTF8)
    $mojibakeIndexLine = ([pscustomobject]@{
        id = $mojibakeThreadId
        thread_name = 'mojibake folder test'
        updated_at = '2026-07-12T00:00:00Z'
    } | ConvertTo-Json -Compress)
    [System.IO.File]::WriteAllText((Join-Path $mojibakeCodexHome 'session_index.jsonl'), $mojibakeIndexLine, [System.Text.Encoding]::UTF8)

    $mojibakeEntry = Get-CodexChatThreadEntries -CodexHome $mojibakeCodexHome | Select-Object -First 1
    Assert-True -Condition ($mojibakeEntry.ProjectName -eq $expectedFolder) -Message "Latin1/Windows-1252 mojibake folder name was not repaired: $($mojibakeEntry.ProjectName)"

    $gbkSessionCodexHome = Join-Path $testRoot 'gbk-session-codex'
    New-Item -ItemType Directory -Path (Join-Path $gbkSessionCodexHome 'sessions\2026\07\13') -Force | Out-Null
    $gbkThreadId = 'test-thread-gbk-session'
    $gbkSessionPath = Join-Path $gbkSessionCodexHome 'sessions\2026\07\13\rollout-test-thread-gbk-session.jsonl'
    $gbkMessage = [string]::Concat([char[]]@(0x524d, 0x9762, 0x7b80, 0x5355, 0x7684, 0x6784, 0x601d, 0x4e00, 0x4e0b, 0xff0c, 0x7136, 0x540e, 0x5e0c, 0x671b, 0x505a, 0x4e00, 0x4e2a))
    $gbkSessionLines = @(
        ([pscustomobject]@{
            timestamp = '2026-07-13T00:00:00Z'
            type = 'session_meta'
            payload = [pscustomobject]@{
                id = $gbkThreadId
                cwd = $testRoot
                timestamp = '2026-07-13T00:00:00Z'
            }
        } | ConvertTo-Json -Compress -Depth 6),
        ([pscustomobject]@{
            timestamp = '2026-07-13T00:00:01Z'
            type = 'event_msg'
            payload = [pscustomobject]@{
                type = 'user_message'
                message = $gbkMessage
            }
        } | ConvertTo-Json -Compress -Depth 6)
    )
    [System.IO.File]::WriteAllLines($gbkSessionPath, $gbkSessionLines, [System.Text.Encoding]::GetEncoding(936))
    $gbkIndexLine = ([pscustomobject]@{
        id = $gbkThreadId
        thread_name = 'gbk session test'
        updated_at = '2026-07-13T00:00:01Z'
    } | ConvertTo-Json -Compress)
    [System.IO.File]::WriteAllText((Join-Path $gbkSessionCodexHome 'session_index.jsonl'), $gbkIndexLine, [System.Text.Encoding]::UTF8)
    $gbkDetail = Get-CodexChatThreadDetail -CodexHome $gbkSessionCodexHome -ThreadId $gbkThreadId
    Assert-True -Condition ($gbkDetail.FirstUserMessage -eq $gbkMessage) -Message "GBK session text was not decoded correctly: $($gbkDetail.FirstUserMessage)"

    New-Item -ItemType Directory -Path $codexHome -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $packageStage 'sessions\2026\07\11') -Force | Out-Null

    $threadId = 'test-thread-large-first-message'
    $sessionRelativePath = 'sessions\2026\07\11\rollout-test-thread-large-first-message.jsonl'
    $longMessage = 'Please import this chat. ' + ('file-content ' * 80)

    $manifest = [pscustomobject]@{
        packageVersion = 2
        exportedAt = '2026-07-11T00:00:00Z'
        threadCount = 1
        threads = @(
            [pscustomobject]@{
                threadId = $threadId
                threadName = ''
                updatedAt = '2026-07-11T00:00:00Z'
                sessionRelativePath = $sessionRelativePath
            }
        )
    }
    [System.IO.File]::WriteAllText((Join-Path $packageStage 'manifest.json'), ($manifest | ConvertTo-Json -Depth 5), [System.Text.Encoding]::UTF8)

    $indexLine = ([pscustomobject]@{
        id = $threadId
        thread_name = ''
        updated_at = '2026-07-11T00:00:00Z'
    } | ConvertTo-Json -Compress)
    [System.IO.File]::WriteAllText((Join-Path $packageStage 'session-index-entry.jsonl'), $indexLine, [System.Text.Encoding]::UTF8)

    $sessionLines = @(
        ([pscustomobject]@{
            timestamp = '2026-07-11T00:00:00Z'
            type = 'session_meta'
            payload = [pscustomobject]@{
                cwd = $testRoot
                timestamp = '2026-07-11T00:00:00Z'
            }
        } | ConvertTo-Json -Compress -Depth 5),
        ([pscustomobject]@{
            timestamp = '2026-07-11T00:00:01Z'
            type = 'event_msg'
            payload = [pscustomobject]@{
                type = 'user_message'
                message = $longMessage
            }
        } | ConvertTo-Json -Compress -Depth 5)
    )
    [System.IO.File]::WriteAllLines((Join-Path $packageStage $sessionRelativePath), $sessionLines, [System.Text.Encoding]::UTF8)

    Compress-Archive -Path (Join-Path $packageStage '*') -DestinationPath $packageZip -Force

    $state = Initialize-CodexStateDb -CodexHome $codexHome -WorkRoot $testRoot
    $python = $state.Python
    $dbPath = $state.DbPath

    Import-CodexChatThreadPackage -CodexHome $codexHome -PackageZip $packageZip | Out-Null

    $readDbScript = Join-Path $testRoot 'read-db.py'
    $readDb = @'
import json
import sqlite3
import sys

con = sqlite3.connect(sys.argv[1])
row = con.execute("select first_user_message, preview, title from threads where id = ?", (sys.argv[2],)).fetchone()
con.close()
print(json.dumps({"first_user_message": row[0], "preview": row[1], "title": row[2]}, ensure_ascii=True))
'@
    [System.IO.File]::WriteAllText($readDbScript, $readDb, [System.Text.Encoding]::UTF8)
    if ($python.Name -eq 'py.exe') {
        $dbJson = & $python.Source -3 $readDbScript $dbPath $threadId
    }
    else {
        $dbJson = & $python.Source $readDbScript $dbPath $threadId
    }

    $row = $dbJson | ConvertFrom-Json
    Assert-True -Condition ($row.first_user_message.Length -le 150) -Message "first_user_message was not capped: $($row.first_user_message.Length)"
    Assert-True -Condition ($row.preview.Length -le 150) -Message "preview was not capped: $($row.preview.Length)"
    Assert-True -Condition ($row.title.Length -le 150) -Message "title was not capped: $($row.title.Length)"

    $importedSession = Join-Path $codexHome $sessionRelativePath
    $sessionText = [System.IO.File]::ReadAllText($importedSession, [System.Text.Encoding]::UTF8)
    Assert-True -Condition ($sessionText.Contains($longMessage)) -Message 'Imported session file did not preserve the full message.'

    $sourceCodexHome = Join-Path $testRoot 'source-codex'
    $targetCodexHome = Join-Path $testRoot 'target-codex'
    New-Item -ItemType Directory -Path (Join-Path $sourceCodexHome 'sessions\2026\07\11') -Force | Out-Null
    New-Item -ItemType Directory -Path $targetCodexHome -Force | Out-Null
    Initialize-CodexStateDb -CodexHome $targetCodexHome -WorkRoot $testRoot | Out-Null

    $assetDir = Join-Path $testRoot 'assets'
    New-Item -ItemType Directory -Path $assetDir -Force | Out-Null
    $imagePath = Join-Path $assetDir 'generated-image.png'
    [byte[]]$imageBytes = 137,80,78,71,13,10,26,10,0,0,0,0
    [System.IO.File]::WriteAllBytes($imagePath, $imageBytes)
    $documentPath = Join-Path $assetDir 'referenced-notes.txt'
    [System.IO.File]::WriteAllText($documentPath, 'referenced notes', [System.Text.Encoding]::UTF8)

    $imageThreadId = 'test-thread-with-image'
    $imageSessionRelativePath = 'sessions\2026\07\11\rollout-test-thread-with-image.jsonl'
    $imageSessionPath = Join-Path $sourceCodexHome $imageSessionRelativePath
    $imageSessionLines = @(
        ([pscustomobject]@{
            timestamp = '2026-07-11T01:00:00Z'
            type = 'session_meta'
            payload = [pscustomobject]@{
                id = $imageThreadId
                cwd = $testRoot
                timestamp = '2026-07-11T01:00:00Z'
            }
        } | ConvertTo-Json -Compress -Depth 6),
        ([pscustomobject]@{
            timestamp = '2026-07-11T01:00:01Z'
            type = 'event_msg'
            payload = [pscustomobject]@{
                type = 'user_message'
                message = "Please keep this image: $imagePath"
            }
        } | ConvertTo-Json -Compress -Depth 6),
        ([pscustomobject]@{
            timestamp = '2026-07-11T01:00:02Z'
            type = 'event_msg'
            payload = [pscustomobject]@{
                type = 'user_message'
                message = "Also keep this document: $documentPath"
            }
        } | ConvertTo-Json -Compress -Depth 6)
    )
    [System.IO.File]::WriteAllLines($imageSessionPath, $imageSessionLines, [System.Text.Encoding]::UTF8)
    $imageIndexLine = ([pscustomobject]@{
        id = $imageThreadId
        thread_name = 'image chat'
        updated_at = '2026-07-11T01:00:01Z'
    } | ConvertTo-Json -Compress)
    [System.IO.File]::WriteAllText((Join-Path $sourceCodexHome 'session_index.jsonl'), $imageIndexLine, [System.Text.Encoding]::UTF8)

    $previewAttachments = @(Get-CodexChatThreadAttachmentEntries -CodexHome $sourceCodexHome -ThreadIds @($imageThreadId))
    Assert-True -Condition ($previewAttachments.Count -eq 2) -Message "Expected two preview attachments, got $($previewAttachments.Count)."
    Assert-True -Condition (@($previewAttachments | Where-Object { $_.OriginalPath -eq $imagePath -and $_.Kind -eq 'Image' }).Count -eq 1) -Message 'Preview did not include the image attachment.'
    Assert-True -Condition (@($previewAttachments | Where-Object { $_.OriginalPath -eq $documentPath -and $_.Kind -eq 'Document' }).Count -eq 1) -Message 'Preview did not include the document attachment.'

    $documentOnlyPackageZip = Join-Path $testRoot 'document-only-package.zip'
    $documentOnlyExport = Export-CodexChatThreads -CodexHome $sourceCodexHome -ThreadIds @($imageThreadId) -DestinationZip $documentOnlyPackageZip -UseAttachmentSelection -IncludedAttachmentPaths @($documentPath)
    Assert-True -Condition ($documentOnlyExport.AttachmentCount -eq 1) -Message "Expected one selected attachment, got $($documentOnlyExport.AttachmentCount)."
    $documentOnlyInspectRoot = Join-Path $testRoot 'inspect-document-only-package'
    Expand-Archive -LiteralPath $documentOnlyPackageZip -DestinationPath $documentOnlyInspectRoot -Force
    $documentOnlyManifest = Get-Content -Raw -LiteralPath (Join-Path $documentOnlyInspectRoot 'attachments-manifest.json') | ConvertFrom-Json
    Assert-True -Condition (@($documentOnlyManifest.attachments).Count -eq 1) -Message 'Selected attachment manifest did not contain exactly one attachment.'
    Assert-True -Condition ([string]$documentOnlyManifest.attachments[0].originalPath -eq $documentPath) -Message 'Selected attachment export did not preserve the requested document.'
    Assert-True -Condition (-not (Get-ChildItem -LiteralPath (Join-Path $documentOnlyInspectRoot 'attachments') -Recurse -File | Where-Object { $_.Name -like '*generated-image.png' })) -Message 'Unselected image was exported.'

    $imagePackageZip = Join-Path $testRoot 'image-package.zip'
    $exportResult = Export-CodexChatThreads -CodexHome $sourceCodexHome -ThreadIds @($imageThreadId) -DestinationZip $imagePackageZip
    Assert-True -Condition ($exportResult.AttachmentCount -eq 2) -Message "Expected two exported attachments, got $($exportResult.AttachmentCount)."

    $inspectRoot = Join-Path $testRoot 'inspect-image-package'
    Expand-Archive -LiteralPath $imagePackageZip -DestinationPath $inspectRoot -Force
    $attachmentManifestPath = Join-Path $inspectRoot 'attachments-manifest.json'
    Assert-True -Condition (Test-Path -LiteralPath $attachmentManifestPath) -Message 'attachments-manifest.json was not exported.'
    $attachmentManifest = Get-Content -Raw -LiteralPath $attachmentManifestPath | ConvertFrom-Json
    Assert-True -Condition (@($attachmentManifest.attachments).Count -eq 2) -Message 'Attachment manifest did not list both attachments.'
    $packagedAttachment = Join-Path $inspectRoot ([string]$attachmentManifest.attachments[0].packageRelativePath)
    Assert-True -Condition (Test-Path -LiteralPath $packagedAttachment) -Message 'Packaged attachment file was missing.'

    $importResult = Import-CodexChatThreadPackage -CodexHome $targetCodexHome -PackageZip $imagePackageZip
    Assert-True -Condition ($importResult.AttachmentCount -eq 2) -Message "Expected two imported attachments, got $($importResult.AttachmentCount)."
    $importedImageSessionPath = Join-Path $targetCodexHome $imageSessionRelativePath
    $importedImageSessionText = [System.IO.File]::ReadAllText($importedImageSessionPath, [System.Text.Encoding]::UTF8)
    Assert-True -Condition (-not $importedImageSessionText.Contains($imagePath)) -Message 'Imported session still references the source image path.'
    Assert-True -Condition ($importedImageSessionText.Contains('imported-attachments')) -Message 'Imported session does not reference imported attachments.'
    $importedAttachmentFiles = @(Get-ChildItem -LiteralPath (Join-Path $targetCodexHome 'imported-attachments') -Recurse -File)
    Assert-True -Condition ($importedAttachmentFiles.Count -eq 2) -Message "Expected two imported attachment files, got $($importedAttachmentFiles.Count)."

    $importedSessionStream = [System.IO.File]::Open(
        $importedImageSessionPath,
        [System.IO.FileMode]::Open,
        [System.IO.FileAccess]::ReadWrite,
        [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete)
    try {
        $overwriteImportResult = Import-CodexChatThreadPackage -CodexHome $targetCodexHome -PackageZip $imagePackageZip
    }
    finally {
        $importedSessionStream.Dispose()
    }
    Assert-True -Condition ($overwriteImportResult.AttachmentCount -eq 2) -Message 'Overwrite import did not preserve attachment import count.'
    $overwrittenImageSessionText = [System.IO.File]::ReadAllText($importedImageSessionPath, [System.Text.Encoding]::UTF8)
    Assert-True -Condition ($overwrittenImageSessionText.Contains('imported-attachments')) -Message 'Overwrite import did not rewrite attachment paths.'

    Write-Host 'CodexChatTransfer tests passed.'
}
finally {
    if (Test-Path -LiteralPath $testRoot) {
        Remove-Item -LiteralPath $testRoot -Recurse -Force
    }
}
