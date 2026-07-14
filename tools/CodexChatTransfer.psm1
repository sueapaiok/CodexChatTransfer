$ErrorActionPreference = 'Stop'

function Get-CodexUtf8NoBomEncoding {
    return New-Object System.Text.UTF8Encoding($false)
}

function ConvertFrom-CodexFileBytes {
    param(
        [Parameter(Mandatory = $true)]
        [byte[]]$Bytes
    )

    $encodings = @(
        (New-Object System.Text.UTF8Encoding($false, $true)),
        ([System.Text.Encoding]::GetEncoding(936, [System.Text.EncoderFallback]::ExceptionFallback, [System.Text.DecoderFallback]::ExceptionFallback)),
        ([System.Text.Encoding]::GetEncoding(1252, [System.Text.EncoderFallback]::ExceptionFallback, [System.Text.DecoderFallback]::ExceptionFallback)),
        ([System.Text.Encoding]::GetEncoding(28591, [System.Text.EncoderFallback]::ExceptionFallback, [System.Text.DecoderFallback]::ExceptionFallback))
    )

    foreach ($encoding in $encodings) {
        try {
            return $encoding.GetString($Bytes).TrimStart([char]0xFEFF)
        }
        catch {
        }
    }

    return [System.Text.Encoding]::UTF8.GetString($Bytes).TrimStart([char]0xFEFF)
}

function Get-CodexFileEncoding {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete)
    try {
        $sampleSize = [Math]::Min([int64]1048576, $stream.Length)
        $sample = New-Object byte[] ([int]$sampleSize)
        $read = $stream.Read($sample, 0, $sample.Length)
        if ($read -lt $sample.Length) {
            $actual = New-Object byte[] $read
            [Array]::Copy($sample, $actual, $read)
            $sample = $actual
        }

        $utf8 = New-Object System.Text.UTF8Encoding($false, $true)
        try {
            [void]$utf8.GetString($sample)
            return [System.Text.Encoding]::UTF8
        }
        catch {
            return [System.Text.Encoding]::GetEncoding(936)
        }
    }
    finally {
        $stream.Dispose()
    }
}

function Read-CodexSharedBytes {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete)
    try {
        $memory = New-Object System.IO.MemoryStream
        try {
            $stream.CopyTo($memory)
            return $memory.ToArray()
        }
        finally {
            $memory.Dispose()
        }
    }
    finally {
        $stream.Dispose()
    }
}

function Read-CodexUtf8Lines {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        return @()
    }

    $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete)
    try {
        $reader = New-Object System.IO.StreamReader($stream, (Get-CodexFileEncoding -Path $Path), $true)
        try {
            $lines = New-Object System.Collections.Generic.List[string]
            while (-not $reader.EndOfStream) {
                $lines.Add($reader.ReadLine())
            }

            return $lines.ToArray()
        }
        finally {
            $reader.Dispose()
        }
    }
    finally {
        $stream.Dispose()
    }
}

function Read-CodexUtf8Text {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    return ConvertFrom-CodexFileBytes -Bytes (Read-CodexSharedBytes -Path $Path)
}

function Write-CodexUtf8Text {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Value
    )

    $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete)
    try {
        $writer = New-Object System.IO.StreamWriter($stream, (Get-CodexUtf8NoBomEncoding))
        try {
            $writer.Write($Value)
        }
        finally {
            $writer.Dispose()
        }
    }
    finally {
        $stream.Dispose()
    }
}

function Write-CodexUtf8Lines {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        [string[]]$Value
    )

    $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete)
    try {
        $writer = New-Object System.IO.StreamWriter($stream, (Get-CodexUtf8NoBomEncoding))
        try {
            foreach ($line in $Value) {
                $writer.WriteLine($line)
            }
        }
        finally {
            $writer.Dispose()
        }
    }
    finally {
        $stream.Dispose()
    }
}

function Get-CodexPythonCommand {
    $python = Get-Command python -ErrorAction SilentlyContinue
    if ($python) {
        return [pscustomobject]@{
            FilePath = $python.Source
            Arguments = @()
        }
    }

    $py = Get-Command py -ErrorAction SilentlyContinue
    if ($py) {
        return [pscustomobject]@{
            FilePath = $py.Source
            Arguments = @('-3')
        }
    }

    return $null
}

function ConvertTo-CodexProcessArgumentString {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Arguments
    )

    $quoted = @()
    foreach ($argument in $Arguments) {
        if ($argument -match '[\s"]') {
            $quoted += '"' + ($argument -replace '"', '\"') + '"'
        }
        else {
            $quoted += $argument
        }
    }

    return ($quoted -join ' ')
}

function Sync-CodexDesktopState {
    param(
        [Parameter(Mandatory = $true)]
        [string]$CodexHome,
        [Parameter(Mandatory = $true)]
        [object[]]$Threads,
        [Parameter(Mandatory = $true)]
        [string[]]$SessionPaths
    )

    $stateDbPath = Join-Path $CodexHome 'state_5.sqlite'
    if (-not (Test-Path -LiteralPath $stateDbPath)) {
        return [pscustomobject]@{
            Status = 'Skipped'
            Reason = "Desktop state database not found: $stateDbPath"
            UpdatedThreads = 0
            BackupPath = $null
            ProjectPaths = @()
        }
    }

    $pythonCommand = Get-CodexPythonCommand
    if (-not $pythonCommand) {
        return [pscustomobject]@{
            Status = 'Skipped'
            Reason = 'Python was not found, so desktop state was not updated.'
            UpdatedThreads = 0
            BackupPath = $null
            ProjectPaths = @()
        }
    }

    $payloadThreads = @()
    for ($i = 0; $i -lt $Threads.Count; $i++) {
        $payloadThreads += [pscustomobject]@{
            threadId = [string]$Threads[$i].threadId
            threadName = [string]$Threads[$i].threadName
            updatedAt = [string]$Threads[$i].updatedAt
            sessionPath = [string]$SessionPaths[$i]
        }
    }

    $payloadPath = Join-Path ([System.IO.Path]::GetTempPath()) "codex-chat-transfer-desktop-state-$([Guid]::NewGuid().ToString('N')).json"
    $scriptPath = Join-Path ([System.IO.Path]::GetTempPath()) "codex-chat-transfer-desktop-state-$([Guid]::NewGuid().ToString('N')).py"

    $pythonScript = @'
import datetime
import json
import ntpath
import os
import shutil
import sqlite3
import sys
import time

codex_home = sys.argv[1]
payload_path = sys.argv[2]
state_db = os.path.join(codex_home, "state_5.sqlite")
user_profile = os.environ.get("USERPROFILE", "")

with open(payload_path, "r", encoding="utf-8") as f:
    payload = json.load(f)

stamp = time.strftime("%Y%m%d-%H%M%S")
state_backup = state_db + ".bak-import-" + stamp

def iso_to_ms(value):
    if not value:
        return int(time.time() * 1000)
    text = str(value).strip()
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    try:
        return int(datetime.datetime.fromisoformat(text).timestamp() * 1000)
    except Exception:
        return int(time.time() * 1000)

def path_exists(path):
    try:
        return bool(path) and os.path.exists(path)
    except Exception:
        return False

def split_user_relative(path):
    drive, rest = ntpath.splitdrive(path)
    parts = [p for p in rest.replace("/", "\\").split("\\") if p]
    if len(parts) >= 3 and parts[0].lower() == "users":
        return parts[2:]
    return None

def same_leaf_candidate(path):
    leaf = ntpath.basename(path.rstrip("\\/"))
    if not leaf:
        return None
    for root_name in ("Documents", "Desktop"):
        root = os.path.join(user_profile, root_name)
        if not os.path.isdir(root):
            continue
        try:
            for name in os.listdir(root):
                candidate = os.path.join(root, name)
                if os.path.isdir(candidate) and name.lower() == leaf.lower():
                    return candidate
        except Exception:
            pass
    return None

def map_project_path(path):
    if not path:
        return path
    normalized = path[4:] if path.startswith("\\\\?\\") else path
    if path_exists(normalized):
        return normalized

    rel = split_user_relative(normalized)
    if rel and user_profile:
        candidate = os.path.join(user_profile, *rel)
        if path_exists(candidate):
            return candidate

    candidate = same_leaf_candidate(normalized)
    if candidate:
        return candidate

    return normalized

def replace_path_text(value, old_path, new_path):
    if not old_path or not new_path or old_path == new_path:
        return value
    pairs = [
        (old_path, new_path),
        (old_path.replace("\\", "/"), new_path.replace("\\", "/")),
    ]
    if old_path.startswith("\\\\?\\"):
        plain_old = old_path[4:]
        pairs.append((plain_old, new_path))
        pairs.append((plain_old.replace("\\", "/"), new_path.replace("\\", "/")))
    else:
        pairs.append(("\\\\?\\" + old_path, new_path))
    out = value
    for old, new in pairs:
        out = out.replace(old, new)
    return out

def walk_replace(value, old_path, new_path):
    if isinstance(value, str):
        return replace_path_text(value, old_path, new_path)
    if isinstance(value, list):
        return [walk_replace(v, old_path, new_path) for v in value]
    if isinstance(value, dict):
        return {k: walk_replace(v, old_path, new_path) for k, v in value.items()}
    return value

def read_session(path):
    meta = {}
    turn = {}
    first_user_message = ""
    last_ts = None
    has_user_event = 0
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            for line in f:
                raw = line.strip()
                if not raw:
                    continue
                try:
                    obj = json.loads(raw)
                except Exception:
                    continue
                ts = obj.get("timestamp")
                if ts:
                    last_ts = ts
                payload = obj.get("payload") or {}
                typ = obj.get("type")
                if typ == "session_meta" and isinstance(payload, dict):
                    meta.update(payload)
                elif typ == "turn_context" and isinstance(payload, dict) and not turn:
                    turn = payload
                elif typ == "event_msg" and isinstance(payload, dict):
                    if payload.get("type") == "user_message":
                        has_user_event = 1
                        if not first_user_message:
                            first_user_message = payload.get("message") or ""
                elif typ == "response_item" and isinstance(payload, dict):
                    if payload.get("type") == "message" and payload.get("role") == "user":
                        has_user_event = 1
                        if not first_user_message:
                            pieces = []
                            for item in payload.get("content") or []:
                                if isinstance(item, dict):
                                    text = item.get("text")
                                    if text and "<environment_context>" not in text:
                                        pieces.append(text)
                            first_user_message = "\n".join(pieces).strip()
    except FileNotFoundError:
        pass
    return meta, turn, first_user_message, last_ts, has_user_event

def rewrite_session_paths(path, old_path, new_path):
    if not old_path or not new_path or old_path == new_path:
        return False, None
    backup_path = path + ".bak-import-" + stamp
    shutil.copy2(path, backup_path)
    changed = False
    new_lines = []
    with open(path, "r", encoding="utf-8", newline="") as f:
        for line in f:
            raw = line.rstrip("\r\n")
            newline = line[len(raw):]
            if not raw:
                new_lines.append(line)
                continue
            try:
                obj = json.loads(raw)
                new_obj = walk_replace(obj, old_path, new_path)
                if new_obj != obj:
                    changed = True
                new_lines.append(json.dumps(new_obj, ensure_ascii=False, separators=(",", ":")) + newline)
            except Exception:
                replaced = replace_path_text(raw, old_path, new_path)
                if replaced != raw:
                    changed = True
                new_lines.append(replaced + newline)
    if changed:
        with open(path, "w", encoding="utf-8", newline="") as f:
            f.writelines(new_lines)
    return changed, backup_path

def json_text(value):
    if value in (None, ""):
        return "{}"
    if isinstance(value, str):
        return value
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"))

MAX_DESKTOP_TEXT_CHARS = 150

def compact_desktop_text(value):
    if not value:
        return ""
    text = str(value).replace("\r", "\n")
    lines = []
    skip_environment = False
    for line in text.split("\n"):
        stripped = line.strip()
        if stripped == "<environment_context>":
            skip_environment = True
            continue
        if stripped == "</environment_context>":
            skip_environment = False
            continue
        if skip_environment:
            continue
        if stripped.startswith("# Files mentioned by the user:"):
            continue
        if stripped:
            lines.append(stripped)
    compacted = " ".join(lines)
    compacted = " ".join(compacted.split())
    if len(compacted) <= MAX_DESKTOP_TEXT_CHARS:
        return compacted
    return compacted[:MAX_DESKTOP_TEXT_CHARS - 3].rstrip() + "..."

con = sqlite3.connect(state_db)
backup_con = sqlite3.connect(state_backup)
con.backup(backup_con)
backup_con.close()
cols = [row[1] for row in con.execute("pragma table_info(threads)")]
cols_set = set(cols)

updated = []
project_paths = []
session_backups = []

for item in payload:
    thread_id = item.get("threadId") or ""
    session_path = item.get("sessionPath") or ""
    if not thread_id or not session_path:
        continue
    session_path = session_path[4:] if session_path.startswith("\\\\?\\") else session_path
    meta, turn, first_user_message, last_ts, has_user_event = read_session(session_path)
    original_cwd = meta.get("cwd") or turn.get("cwd") or ""
    mapped_cwd = map_project_path(original_cwd)
    changed, session_backup = rewrite_session_paths(session_path, original_cwd, mapped_cwd)
    if changed and session_backup:
        session_backups.append(session_backup)
        meta, turn, first_user_message, last_ts, has_user_event = read_session(session_path)

    created_ms = iso_to_ms(meta.get("timestamp") or item.get("updatedAt") or last_ts)
    updated_ms = iso_to_ms(item.get("updatedAt") or last_ts or meta.get("timestamp"))
    created_s = created_ms // 1000
    updated_s = updated_ms // 1000
    first_user_message_for_desktop = compact_desktop_text(first_user_message)
    title = compact_desktop_text(item.get("threadName") or first_user_message_for_desktop) or "(no title)"
    preview = first_user_message_for_desktop or title

    values = {
        "id": thread_id,
        "rollout_path": session_path,
        "created_at": created_s,
        "updated_at": updated_s,
        "source": meta.get("source") or "vscode",
        "model_provider": meta.get("model_provider") or "openai",
        "cwd": mapped_cwd,
        "title": title,
        "sandbox_policy": json_text(turn.get("sandbox_policy")),
        "approval_mode": json_text(turn.get("approval_policy") or meta.get("approval_policy") or "on-request"),
        "tokens_used": 0,
        "has_user_event": has_user_event,
        "archived": 0,
        "archived_at": None,
        "git_sha": None,
        "git_branch": None,
        "git_origin_url": None,
        "cli_version": meta.get("cli_version") or "",
        "first_user_message": first_user_message_for_desktop,
        "agent_nickname": None,
        "agent_role": None,
        "memory_mode": "enabled",
        "model": meta.get("model") or None,
        "reasoning_effort": meta.get("reasoning_effort") or None,
        "agent_path": None,
        "created_at_ms": created_ms,
        "updated_at_ms": updated_ms,
        "thread_source": meta.get("thread_source") or "user",
        "preview": preview,
        "recency_at": updated_s,
        "recency_at_ms": updated_ms,
    }

    insert_cols = [c for c in cols if c in values]
    placeholders = ",".join(["?"] * len(insert_cols))
    assignments = ",".join([c + "=excluded." + c for c in insert_cols if c != "id"])
    sql = (
        "insert into threads (" + ",".join(insert_cols) + ") values (" + placeholders + ") "
        "on conflict(id) do update set " + assignments
    )
    con.execute(sql, [values[c] for c in insert_cols])
    updated.append(thread_id)
    project_paths.append(mapped_cwd)

con.commit()
try:
    con.execute("pragma wal_checkpoint(full)")
except Exception:
    pass
con.close()

print(json.dumps({
    "status": "Updated",
    "updatedThreads": len(updated),
    "backupPath": state_backup,
    "sessionBackups": session_backups,
    "projectPaths": sorted(set(project_paths)),
}, ensure_ascii=False))
'@

    try {
        Write-CodexUtf8Text -Path $payloadPath -Value (ConvertTo-Json -InputObject @($payloadThreads) -Depth 6)
        Write-CodexUtf8Text -Path $scriptPath -Value $pythonScript

        $arguments = @($pythonCommand.Arguments)
        $arguments += @($scriptPath, $CodexHome, $payloadPath)
        $startInfo = New-Object System.Diagnostics.ProcessStartInfo
        $startInfo.FileName = $pythonCommand.FilePath
        $startInfo.Arguments = ConvertTo-CodexProcessArgumentString -Arguments $arguments
        $startInfo.UseShellExecute = $false
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError = $true
        $process = New-Object System.Diagnostics.Process
        $process.StartInfo = $startInfo
        [void]$process.Start()
        $stdout = $process.StandardOutput.ReadToEnd()
        $stderr = $process.StandardError.ReadToEnd()
        $process.WaitForExit()

        if ($process.ExitCode -ne 0) {
            return [pscustomobject]@{
                Status = 'Failed'
                Reason = (($stdout, $stderr) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join "`n"
                UpdatedThreads = 0
                BackupPath = $null
                ProjectPaths = @()
            }
        }

        $jsonLine = @(($stdout -split "`r?`n") | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })[-1]
        $parsed = $jsonLine | ConvertFrom-Json
        return [pscustomobject]@{
            Status = [string]$parsed.status
            Reason = ''
            UpdatedThreads = [int]$parsed.updatedThreads
            BackupPath = [string]$parsed.backupPath
            SessionBackups = @($parsed.sessionBackups)
            ProjectPaths = @($parsed.projectPaths)
        }
    }
    finally {
        Remove-Item -LiteralPath $payloadPath -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $scriptPath -Force -ErrorAction SilentlyContinue
    }
}

function Get-CodexSessionIndexEntries {
    param(
        [Parameter(Mandatory = $true)]
        [string]$CodexHome
    )

    $indexPath = Join-Path $CodexHome 'session_index.jsonl'
    if (-not (Test-Path -LiteralPath $indexPath)) {
        return @()
    }

    $entries = @()
    foreach ($line in Read-CodexUtf8Lines -Path $indexPath) {
        if ([string]::IsNullOrWhiteSpace($line)) {
            continue
        }

        try {
            $json = $line | ConvertFrom-Json
            $entries += [pscustomobject]@{
                Id = [string]$json.id
                ThreadName = ConvertFrom-CodexMojibake -Value ([string]$json.thread_name)
                UpdatedAt = [string]$json.updated_at
                CreatedAt = ''
                ProjectName = ''
                ProjectPath = ''
                SessionPath = ''
                RawLine = $line
            }
        }
        catch {
            $entries += [pscustomobject]@{
                Id = ''
                ThreadName = '[unreadable index line]'
                UpdatedAt = ''
                CreatedAt = ''
                ProjectName = ''
                ProjectPath = ''
                SessionPath = ''
                RawLine = $line
            }
        }
    }

    return $entries
}

function New-CodexSessionIndexLine {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Id,
        [string]$ThreadName,
        [string]$UpdatedAt
    )

    return ([pscustomobject]@{
        id = $Id
        thread_name = $ThreadName
        updated_at = $UpdatedAt
    } | ConvertTo-Json -Compress)
}

function ConvertFrom-CodexMojibake {
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return $Value
    }

    $sourceEncodings = @(936, 1252, 28591)
    foreach ($codePage in $sourceEncodings) {
        try {
            $encoding = [System.Text.Encoding]::GetEncoding(
                $codePage,
                [System.Text.EncoderFallback]::ExceptionFallback,
                [System.Text.DecoderFallback]::ExceptionFallback)
            $bytes = $encoding.GetBytes($Value)
            $candidate = [System.Text.Encoding]::UTF8.GetString($bytes)
            if (-not [string]::IsNullOrWhiteSpace($candidate) -and
                $candidate -ne $Value -and
                $candidate.IndexOf([char]0xFFFD) -lt 0) {
                return $candidate
            }
        }
        catch {
        }
    }

    return $Value
}
function Get-CodexProjectNameFromPath {
    param([string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) {
        return ''
    }

    $normalized = ConvertFrom-CodexMojibake -Value $Path
    $longPathPrefix = '{0}{0}?{0}' -f [char]92
    if ($normalized.StartsWith($longPathPrefix)) {
        $normalized = $normalized.Substring(4)
    }

    return [System.IO.Path]::GetFileName($normalized.TrimEnd([char[]]@([char]92, [char]47)))
}

function Get-CodexSessionSummaryInfo {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SessionFile
    )

    if (-not (Test-Path -LiteralPath $SessionFile)) {
        return [pscustomobject]@{
            CreatedAt = ''
            ProjectName = ''
            ProjectPath = ''
            FirstUserMessage = ''
            SessionPath = ''
        }
    }

    $createdAt = ''
    $projectPath = ''
    $firstUserMessage = ''

    $stream = [System.IO.File]::Open($SessionFile, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete)
    try {
        $reader = New-Object System.IO.StreamReader($stream, (Get-CodexFileEncoding -Path $SessionFile), $true)
        try {
            while (-not $reader.EndOfStream) {
                $line = $reader.ReadLine()
                if ([string]::IsNullOrWhiteSpace($line)) {
                    continue
                }

                try {
                    $json = $line | ConvertFrom-Json
                    $payload = $json.payload
                    if ([string]::IsNullOrWhiteSpace($createdAt) -and -not [string]::IsNullOrWhiteSpace([string]$json.timestamp)) {
                        $createdAt = [string]$json.timestamp
                    }

                    if ($json.type -eq 'session_meta' -and $payload) {
                        if (-not [string]::IsNullOrWhiteSpace([string]$payload.timestamp)) {
                            $createdAt = [string]$payload.timestamp
                        }
                        if ([string]::IsNullOrWhiteSpace($projectPath) -and -not [string]::IsNullOrWhiteSpace([string]$payload.cwd)) {
                            $projectPath = ConvertFrom-CodexMojibake -Value ([string]$payload.cwd)
                        }
                    }
                    elseif ($json.type -eq 'turn_context' -and $payload) {
                        if ([string]::IsNullOrWhiteSpace($projectPath) -and -not [string]::IsNullOrWhiteSpace([string]$payload.cwd)) {
                            $projectPath = ConvertFrom-CodexMojibake -Value ([string]$payload.cwd)
                        }
                    }
                    elseif ($json.type -eq 'event_msg' -and $payload) {
                        if ([string]::IsNullOrWhiteSpace($firstUserMessage) -and $payload.type -eq 'user_message') {
                            $firstUserMessage = ConvertFrom-CodexMojibake -Value ([string]$payload.message)
                        }
                    }
                    elseif ($json.type -eq 'response_item' -and $payload) {
                        if ([string]::IsNullOrWhiteSpace($firstUserMessage) -and $payload.type -eq 'message' -and $payload.role -eq 'user') {
                            $pieces = @()
                            foreach ($item in @($payload.content)) {
                                if ($item.type -eq 'input_text' -or $item.type -eq 'text') {
                                    $text = [string]$item.text
                                    if (-not [string]::IsNullOrWhiteSpace($text) -and $text -notmatch '<environment_context>') {
                                        $pieces += $text
                                    }
                                }
                            }
                            $firstUserMessage = ConvertFrom-CodexMojibake -Value (($pieces -join "`n").Trim())
                        }
                    }

                    if (-not [string]::IsNullOrWhiteSpace($createdAt) -and
                        -not [string]::IsNullOrWhiteSpace($projectPath) -and
                        -not [string]::IsNullOrWhiteSpace($firstUserMessage)) {
                        break
                    }
                }
                catch {
                    continue
                }
            }
        }
        finally {
            $reader.Dispose()
        }
    }
    finally {
        $stream.Dispose()
    }

    return [pscustomobject]@{
        CreatedAt = $createdAt
        ProjectName = Get-CodexProjectNameFromPath -Path $projectPath
        ProjectPath = $projectPath
        FirstUserMessage = $firstUserMessage
        SessionPath = $SessionFile
    }
}

function Get-CodexDesktopThreadEntries {
    param(
        [Parameter(Mandatory = $true)]
        [string]$CodexHome
    )

    $stateDbPath = Join-Path $CodexHome 'state_5.sqlite'
    if (-not (Test-Path -LiteralPath $stateDbPath)) {
        return @()
    }

    $pythonCommand = Get-CodexPythonCommand
    if (-not $pythonCommand) {
        return @()
    }

    $scriptPath = Join-Path ([System.IO.Path]::GetTempPath()) "codex-chat-transfer-list-$([Guid]::NewGuid().ToString('N')).py"
    $pythonScript = @'
import datetime
import json
import ntpath
import sqlite3
import sys

db_path = sys.argv[1]

def to_iso(value):
    if value in (None, ""):
        return ""
    try:
        number = int(value)
    except Exception:
        return str(value)
    if number > 100000000000:
        seconds = number / 1000.0
    else:
        seconds = float(number)
    try:
        return datetime.datetime.fromtimestamp(seconds, datetime.timezone.utc).isoformat().replace("+00:00", "Z")
    except Exception:
        return str(value)

con = sqlite3.connect("file:" + db_path + "?mode=ro", uri=True)
cols = [row[1] for row in con.execute("pragma table_info(threads)")]
if not cols:
    raise SystemExit(0)

select_cols = []
for name in ("id", "title", "updated_at_ms", "updated_at", "created_at_ms", "created_at", "archived", "cwd", "rollout_path"):
    if name in cols:
        select_cols.append(name)

for row in con.execute("select " + ",".join(select_cols) + " from threads"):
    data = dict(zip(select_cols, row))
    updated = data.get("updated_at_ms") or data.get("updated_at") or data.get("created_at_ms") or data.get("created_at")
    created = data.get("created_at_ms") or data.get("created_at")
    print(json.dumps({
        "id": data.get("id") or "",
        "thread_name": data.get("title") or "(no title)",
        "updated_at": to_iso(updated),
        "created_at": to_iso(created),
        "project_path": data.get("cwd") or "",
        "project_name": ntpath.basename((data.get("cwd") or "").rstrip("\\/")) if data.get("cwd") else "",
        "session_path": data.get("rollout_path") or "",
    }, ensure_ascii=False))

con.close()
'@

    try {
        Write-CodexUtf8Text -Path $scriptPath -Value $pythonScript
        $arguments = @($pythonCommand.Arguments)
        $arguments += @($scriptPath, $stateDbPath)

        $startInfo = New-Object System.Diagnostics.ProcessStartInfo
        $startInfo.FileName = $pythonCommand.FilePath
        $startInfo.Arguments = ConvertTo-CodexProcessArgumentString -Arguments $arguments
        $startInfo.UseShellExecute = $false
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError = $true
        $process = New-Object System.Diagnostics.Process
        $process.StartInfo = $startInfo
        [void]$process.Start()
        $stdout = $process.StandardOutput.ReadToEnd()
        $stderr = $process.StandardError.ReadToEnd()
        $process.WaitForExit()

        if ($process.ExitCode -ne 0 -or [string]::IsNullOrWhiteSpace($stdout)) {
            return @()
        }

        $rows = @(($stdout -split "`r?`n") |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
            ForEach-Object { $_ | ConvertFrom-Json })
        $entries = @()
        foreach ($row in $rows) {
            $id = [string]$row.id
            if ([string]::IsNullOrWhiteSpace($id)) {
                continue
            }

            $threadName = ConvertFrom-CodexMojibake -Value ([string]$row.thread_name)
            $projectPath = ConvertFrom-CodexMojibake -Value ([string]$row.project_path)
            $updatedAt = [string]$row.updated_at
            $entries += [pscustomobject]@{
                Id = $id
                ThreadName = $threadName
                UpdatedAt = $updatedAt
                CreatedAt = [string]$row.created_at
                ProjectName = Get-CodexProjectNameFromPath -Path $projectPath
                ProjectPath = $projectPath
                SessionPath = ConvertFrom-CodexMojibake -Value ([string]$row.session_path)
                RawLine = New-CodexSessionIndexLine -Id $id -ThreadName $threadName -UpdatedAt $updatedAt
            }
        }

        return $entries
    }
    finally {
        Remove-Item -LiteralPath $scriptPath -Force -ErrorAction SilentlyContinue
    }
}

function Get-CodexChatThreadEntries {
    param(
        [Parameter(Mandatory = $true)]
        [string]$CodexHome
    )

    $merged = @{}
    foreach ($entry in @(Get-CodexSessionIndexEntries -CodexHome $CodexHome)) {
        if (-not [string]::IsNullOrWhiteSpace($entry.Id)) {
            $merged[$entry.Id] = $entry
        }
    }

    foreach ($entry in @(Get-CodexDesktopThreadEntries -CodexHome $CodexHome)) {
        if (-not [string]::IsNullOrWhiteSpace($entry.Id)) {
            $merged[$entry.Id] = $entry
        }
    }

    foreach ($entry in @($merged.Values)) {
        if ([string]::IsNullOrWhiteSpace([string]$entry.ProjectName) -or [string]::IsNullOrWhiteSpace([string]$entry.CreatedAt)) {
            try {
                $sessionFile = [string]$entry.SessionPath
                if ([string]::IsNullOrWhiteSpace($sessionFile) -or -not (Test-Path -LiteralPath $sessionFile)) {
                    $sessionFile = Find-CodexSessionFile -CodexHome $CodexHome -ThreadId $entry.Id
                }
                $sessionInfo = Get-CodexSessionSummaryInfo -SessionFile $sessionFile
                if ([string]::IsNullOrWhiteSpace([string]$entry.CreatedAt)) {
                    $entry.CreatedAt = $sessionInfo.CreatedAt
                }
                if ([string]::IsNullOrWhiteSpace([string]$entry.ProjectName)) {
                    $entry.ProjectName = $sessionInfo.ProjectName
                    $entry.ProjectPath = $sessionInfo.ProjectPath
                }
                if ([string]::IsNullOrWhiteSpace([string]$entry.SessionPath)) {
                    $entry.SessionPath = $sessionInfo.SessionPath
                }
            }
            catch {
            }
        }
    }

    return @($merged.Values)
}

function Get-CodexChatThreadDetail {
    param(
        [Parameter(Mandatory = $true)]
        [string]$CodexHome,
        [Parameter(Mandatory = $true)]
        [string]$ThreadId
    )

    $entry = Get-CodexChatThreadEntries -CodexHome $CodexHome |
        Where-Object { $_.Id -eq $ThreadId } |
        Select-Object -First 1
    if (-not $entry) {
        throw "Thread id not found: $ThreadId"
    }

    $sessionFile = [string]$entry.SessionPath
    if ([string]::IsNullOrWhiteSpace($sessionFile) -or -not (Test-Path -LiteralPath $sessionFile)) {
        $sessionFile = Find-CodexSessionFile -CodexHome $CodexHome -ThreadId $ThreadId
    }

    $sessionInfo = Get-CodexSessionSummaryInfo -SessionFile $sessionFile
    return [pscustomobject]@{
        Id = [string]$entry.Id
        ThreadName = [string]$entry.ThreadName
        UpdatedAt = [string]$entry.UpdatedAt
        CreatedAt = if ([string]::IsNullOrWhiteSpace([string]$entry.CreatedAt)) { $sessionInfo.CreatedAt } else { [string]$entry.CreatedAt }
        ProjectName = if ([string]::IsNullOrWhiteSpace([string]$entry.ProjectName)) { $sessionInfo.ProjectName } else { [string]$entry.ProjectName }
        ProjectPath = if ([string]::IsNullOrWhiteSpace([string]$entry.ProjectPath)) { $sessionInfo.ProjectPath } else { [string]$entry.ProjectPath }
        SessionPath = $sessionFile
        FirstUserMessage = $sessionInfo.FirstUserMessage
    }
}

function ConvertTo-CodexRelativePath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$BasePath,
        [Parameter(Mandatory = $true)]
        [string]$FullPath
    )

    $base = [System.IO.Path]::GetFullPath($BasePath).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
    $full = [System.IO.Path]::GetFullPath($FullPath)
    if (-not $full.StartsWith($base, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Path is not under Codex home: $FullPath"
    }

    return $full.Substring($base.Length)
}

function Test-CodexSafeRelativePath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RelativePath
    )

    if ([System.IO.Path]::IsPathRooted($RelativePath)) {
        return $false
    }

    $parts = $RelativePath -split '[\\/]'
    return -not ($parts -contains '..')
}

function Find-CodexSessionFile {
    param(
        [Parameter(Mandatory = $true)]
        [string]$CodexHome,
        [Parameter(Mandatory = $true)]
        [string]$ThreadId
    )

    $sessionsRoot = Join-Path $CodexHome 'sessions'
    if (-not (Test-Path -LiteralPath $sessionsRoot)) {
        throw "Codex sessions folder not found: $sessionsRoot"
    }

    $matches = Get-ChildItem -LiteralPath $sessionsRoot -Recurse -File -Filter "*.jsonl" |
        Where-Object { $_.Name -like "*$ThreadId*" } |
        Sort-Object LastWriteTime -Descending

    if ($matches.Count -eq 0) {
        throw "No session file found for thread id $ThreadId"
    }

    return $matches[0].FullName
}

function Get-CodexAttachmentCandidatesFromText {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Text
    )

    $extensions = 'png|jpg|jpeg|webp|gif|bmp|tif|tiff|pdf|doc|docx|xls|xlsx|ppt|pptx|txt|md|csv|json|zip|7z|rar|mp3|wav|mp4|mov|webm'
    $patterns = @(
        "(?i)([A-Z]:\\[^`"'<>\|\r\n]+?\.($extensions))",
        "(?i)(?:^|[\s`"'\(])(\\\\[^`"'<>\|\r\n]+?\.($extensions))",
        "(?i)(file:///[^`"'<>\|\r\n]+?\.($extensions))"
    )

    $paths = New-Object System.Collections.Generic.List[string]
    foreach ($pattern in $patterns) {
        foreach ($match in [regex]::Matches($Text, $pattern)) {
            $value = $match.Groups[1].Value.Trim()
            if ($value.StartsWith('file:///', [System.StringComparison]::OrdinalIgnoreCase)) {
                try {
                    $value = ([uri]$value).LocalPath
                }
                catch {
                    continue
                }
            }
            $value = $value.TrimEnd('.', ',', ';', ')', ']')
            if (-not [string]::IsNullOrWhiteSpace($value)) {
                try {
                    $paths.Add([System.IO.Path]::GetFullPath($value))
                }
                catch {
                }
            }
        }
    }

    return @($paths | Select-Object -Unique)
}

function Get-CodexAttachmentKind {
    param([string]$Path)

    $extension = [System.IO.Path]::GetExtension($Path).TrimStart('.').ToLowerInvariant()
    if (@('png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp', 'tif', 'tiff') -contains $extension) {
        return 'Image'
    }
    if (@('pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'txt', 'md', 'csv', 'json') -contains $extension) {
        return 'Document'
    }
    if (@('mp3', 'wav') -contains $extension) {
        return 'Audio'
    }
    if (@('mp4', 'mov', 'webm') -contains $extension) {
        return 'Video'
    }
    if (@('zip', '7z', 'rar') -contains $extension) {
        return 'Archive'
    }
    return 'File'
}

function Get-CodexChatThreadAttachmentEntries {
    param(
        [Parameter(Mandatory = $true)]
        [string]$CodexHome,
        [Parameter(Mandatory = $true)]
        [string[]]$ThreadIds
    )

    $uniqueThreadIds = @($ThreadIds | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
    if ($uniqueThreadIds.Count -eq 0) {
        return @()
    }

    $indexEntries = Get-CodexChatThreadEntries -CodexHome $CodexHome
    $attachments = @()
    $seen = @{}
    foreach ($threadId in $uniqueThreadIds) {
        $entry = $indexEntries | Where-Object { $_.Id -eq $threadId } | Select-Object -First 1
        if (-not $entry) {
            continue
        }

        try {
            $sessionFile = Find-CodexSessionFile -CodexHome $CodexHome -ThreadId $threadId
            $sessionText = Read-CodexUtf8Text -Path $sessionFile
        }
        catch {
            continue
        }

        foreach ($attachmentPath in @(Get-CodexAttachmentCandidatesFromText -Text $sessionText)) {
            $key = "{0}|{1}" -f $threadId, $attachmentPath.ToLowerInvariant()
            if ($seen.ContainsKey($key)) {
                continue
            }
            $seen[$key] = $true

            $exists = Test-Path -LiteralPath $attachmentPath -PathType Leaf
            $length = 0L
            if ($exists) {
                try {
                    $length = (Get-Item -LiteralPath $attachmentPath).Length
                }
                catch {
                    $exists = $false
                }
            }

            $attachments += [pscustomobject]@{
                ThreadId = [string]$threadId
                ThreadName = [string]$entry.ThreadName
                OriginalPath = [string]$attachmentPath
                FileName = [System.IO.Path]::GetFileName($attachmentPath)
                Extension = [System.IO.Path]::GetExtension($attachmentPath).TrimStart('.').ToLowerInvariant()
                Kind = Get-CodexAttachmentKind -Path $attachmentPath
                Exists = [bool]$exists
                Length = [int64]$length
                DefaultSelected = [bool]($exists -and $length -le 52428800)
            }
        }
    }

    return @($attachments | Sort-Object ThreadName, Kind, FileName, OriginalPath)
}

function Get-CodexAttachmentPackageName {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes([System.IO.Path]::GetFullPath($Path).ToLowerInvariant())
        $hash = [System.BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-', '').Substring(0, 16).ToLowerInvariant()
    }
    finally {
        $sha.Dispose()
    }

    $fileName = [System.IO.Path]::GetFileName($Path)
    return "$hash-$fileName"
}

function ConvertTo-CodexJsonEscapedString {
    param([string]$Value)

    if ($null -eq $Value) {
        return ''
    }

    $json = ConvertTo-Json -InputObject $Value -Compress
    if ($json.Length -ge 2) {
        return $json.Substring(1, $json.Length - 2)
    }

    return $Value
}

function Update-CodexTextPathReferences {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Text,
        [Parameter(Mandatory = $true)]
        [hashtable]$PathMap
    )

    $updated = $Text
    foreach ($originalPath in $PathMap.Keys) {
        $targetPath = [string]$PathMap[$originalPath]
        if ([string]::IsNullOrWhiteSpace($originalPath) -or [string]::IsNullOrWhiteSpace($targetPath)) {
            continue
        }

        $pairs = @(
            @([string]$originalPath, $targetPath),
            @(([string]$originalPath).Replace('\', '/'), $targetPath.Replace('\', '/')),
            @((ConvertTo-CodexJsonEscapedString -Value ([string]$originalPath)), (ConvertTo-CodexJsonEscapedString -Value $targetPath)),
            @((ConvertTo-CodexJsonEscapedString -Value (([string]$originalPath).Replace('\', '/'))), (ConvertTo-CodexJsonEscapedString -Value ($targetPath.Replace('\', '/'))))
        )

        foreach ($pair in $pairs) {
            if (-not [string]::IsNullOrWhiteSpace($pair[0])) {
                $updated = $updated.Replace($pair[0], $pair[1])
            }
        }
    }

    return $updated
}

function Update-CodexSessionAttachmentPaths {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SessionPath,
        [Parameter(Mandatory = $true)]
        [hashtable]$PathMap
    )

    if ($PathMap.Count -eq 0) {
        return
    }

    $text = Read-CodexUtf8Text -Path $SessionPath
    $updated = Update-CodexTextPathReferences -Text $text -PathMap $PathMap
    if ($updated -ne $text) {
        Write-CodexUtf8Text -Path $SessionPath -Value $updated
    }
}

function Export-CodexChatThread {
    param(
        [Parameter(Mandatory = $true)]
        [string]$CodexHome,
        [Parameter(Mandatory = $true)]
        [string]$ThreadId,
        [Parameter(Mandatory = $true)]
        [string]$DestinationZip
    )

    $result = Export-CodexChatThreads -CodexHome $CodexHome -ThreadIds @($ThreadId) -DestinationZip $DestinationZip
    return [pscustomobject]@{
        ThreadId = $result.Threads[0].ThreadId
        ThreadName = $result.Threads[0].ThreadName
        PackagePath = $result.PackagePath
        SessionRelativePath = $result.Threads[0].SessionRelativePath
    }
}

function Export-CodexChatThreads {
    param(
        [Parameter(Mandatory = $true)]
        [string]$CodexHome,
        [Parameter(Mandatory = $true)]
        [string[]]$ThreadIds,
        [Parameter(Mandatory = $true)]
        [string]$DestinationZip,
        [switch]$UseAttachmentSelection,
        [string[]]$IncludedAttachmentPaths = @()
    )

    $uniqueThreadIds = @($ThreadIds | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
    if ($uniqueThreadIds.Count -eq 0) {
        throw 'Select at least one chat to export.'
    }

    $includedAttachmentLookup = @{}
    if ($UseAttachmentSelection) {
        foreach ($path in @($IncludedAttachmentPaths)) {
            if ([string]::IsNullOrWhiteSpace($path)) {
                continue
            }
            try {
                $includedAttachmentLookup[[System.IO.Path]::GetFullPath($path).ToLowerInvariant()] = $true
            }
            catch {
            }
        }
    }

    $indexEntries = Get-CodexChatThreadEntries -CodexHome $CodexHome
    $threadPackages = @()
    foreach ($threadId in $uniqueThreadIds) {
        $entry = $indexEntries | Where-Object { $_.Id -eq $threadId } | Select-Object -First 1
        if (-not $entry) {
            throw "Thread id not found: $threadId"
        }

        $sessionFile = Find-CodexSessionFile -CodexHome $CodexHome -ThreadId $threadId
        $sessionRelativePath = ConvertTo-CodexRelativePath -BasePath $CodexHome -FullPath $sessionFile
        $threadPackages += [pscustomobject]@{
            ThreadId = $entry.Id
            ThreadName = $entry.ThreadName
            UpdatedAt = $entry.UpdatedAt
            RawLine = $entry.RawLine
            SessionFile = $sessionFile
            SessionRelativePath = $sessionRelativePath
        }
    }

    $stageRoot = Join-Path ([System.IO.Path]::GetTempPath()) "codex-chat-transfer-export-$([Guid]::NewGuid().ToString('N'))"
    New-Item -ItemType Directory -Path $stageRoot -Force | Out-Null

    try {
        $manifest = [pscustomobject]@{
            packageVersion = 2
            exportedAt = (Get-Date).ToUniversalTime().ToString('o')
            threadCount = $threadPackages.Count
            threads = @($threadPackages | ForEach-Object {
                [pscustomobject]@{
                    threadId = $_.ThreadId
                    threadName = $_.ThreadName
                    updatedAt = $_.UpdatedAt
                    sessionRelativePath = $_.SessionRelativePath
                }
            })
        }

        Write-CodexUtf8Text -Path (Join-Path $stageRoot 'manifest.json') -Value ($manifest | ConvertTo-Json -Depth 5)
        Write-CodexUtf8Lines -Path (Join-Path $stageRoot 'session-index-entry.jsonl') -Value @($threadPackages | ForEach-Object { $_.RawLine })

        $attachmentEntries = @()
        $missingAttachmentEntries = @()
        foreach ($threadPackage in $threadPackages) {
            $stagedSessionPath = Join-Path $stageRoot $threadPackage.SessionRelativePath
            New-Item -ItemType Directory -Path (Split-Path -Parent $stagedSessionPath) -Force | Out-Null
            Copy-Item -LiteralPath $threadPackage.SessionFile -Destination $stagedSessionPath -Force

            $sessionText = Read-CodexUtf8Text -Path $threadPackage.SessionFile
            $attachmentPaths = @(Get-CodexAttachmentCandidatesFromText -Text $sessionText)
            foreach ($attachmentPath in $attachmentPaths) {
                $attachmentKey = ''
                try {
                    $attachmentKey = [System.IO.Path]::GetFullPath($attachmentPath).ToLowerInvariant()
                }
                catch {
                    continue
                }
                if ($UseAttachmentSelection -and -not $includedAttachmentLookup.ContainsKey($attachmentKey)) {
                    continue
                }

                if (-not (Test-Path -LiteralPath $attachmentPath -PathType Leaf)) {
                    $missingAttachmentEntries += [pscustomobject]@{
                        threadId = $threadPackage.ThreadId
                        originalPath = $attachmentPath
                    }
                    continue
                }

                $packageFileName = Get-CodexAttachmentPackageName -Path $attachmentPath
                $packageRelativePath = Join-Path (Join-Path 'attachments' $threadPackage.ThreadId) $packageFileName
                $stagedAttachmentPath = Join-Path $stageRoot $packageRelativePath
                New-Item -ItemType Directory -Path (Split-Path -Parent $stagedAttachmentPath) -Force | Out-Null
                Copy-Item -LiteralPath $attachmentPath -Destination $stagedAttachmentPath -Force

                $attachmentEntries += [pscustomobject]@{
                    threadId = $threadPackage.ThreadId
                    originalPath = $attachmentPath
                    packageRelativePath = $packageRelativePath
                    fileName = [System.IO.Path]::GetFileName($attachmentPath)
                    kind = Get-CodexAttachmentKind -Path $attachmentPath
                    length = (Get-Item -LiteralPath $attachmentPath).Length
                }
            }
        }

        $attachmentManifest = [pscustomobject]@{
            packageVersion = 1
            attachmentCount = $attachmentEntries.Count
            missingAttachmentCount = $missingAttachmentEntries.Count
            attachments = @($attachmentEntries)
            missingAttachments = @($missingAttachmentEntries)
        }
        Write-CodexUtf8Text -Path (Join-Path $stageRoot 'attachments-manifest.json') -Value ($attachmentManifest | ConvertTo-Json -Depth 8)

        $destinationParent = Split-Path -Parent $DestinationZip
        if ($destinationParent -and -not (Test-Path -LiteralPath $destinationParent)) {
            New-Item -ItemType Directory -Path $destinationParent -Force | Out-Null
        }

        if (Test-Path -LiteralPath $DestinationZip) {
            Remove-Item -LiteralPath $DestinationZip -Force
        }

        Compress-Archive -Path (Join-Path $stageRoot '*') -DestinationPath $DestinationZip -Force

        return [pscustomobject]@{
            PackagePath = $DestinationZip
            ThreadCount = $threadPackages.Count
            AttachmentCount = $attachmentEntries.Count
            MissingAttachmentCount = $missingAttachmentEntries.Count
            Threads = @($threadPackages | ForEach-Object {
                [pscustomobject]@{
                    ThreadId = $_.ThreadId
                    ThreadName = $_.ThreadName
                    SessionRelativePath = $_.SessionRelativePath
                }
            })
        }
    }
    finally {
        if (Test-Path -LiteralPath $stageRoot) {
            Remove-Item -LiteralPath $stageRoot -Recurse -Force
        }
    }
}

function Import-CodexChatThreadPackage {
    param(
        [Parameter(Mandatory = $true)]
        [string]$CodexHome,
        [Parameter(Mandatory = $true)]
        [string]$PackageZip
    )

    if (-not (Test-Path -LiteralPath $PackageZip)) {
        throw "Package not found: $PackageZip"
    }

    $stageRoot = Join-Path ([System.IO.Path]::GetTempPath()) "codex-chat-transfer-import-$([Guid]::NewGuid().ToString('N'))"
    New-Item -ItemType Directory -Path $stageRoot -Force | Out-Null

    try {
        Expand-Archive -LiteralPath $PackageZip -DestinationPath $stageRoot -Force

        $manifestPath = Join-Path $stageRoot 'manifest.json'
        $indexEntryPath = Join-Path $stageRoot 'session-index-entry.jsonl'
        if (-not (Test-Path -LiteralPath $manifestPath)) {
            throw 'Package is missing manifest.json'
        }
        if (-not (Test-Path -LiteralPath $indexEntryPath)) {
            throw 'Package is missing session-index-entry.jsonl'
        }

        $manifest = Read-CodexUtf8Text -Path $manifestPath | ConvertFrom-Json
        $threads = @()
        if ($manifest.threads) {
            $threads = @($manifest.threads)
        }
        else {
            $threads = @([pscustomobject]@{
                threadId = [string]$manifest.threadId
                threadName = [string]$manifest.threadName
                updatedAt = [string]$manifest.updatedAt
                sessionRelativePath = [string]$manifest.sessionRelativePath
            })
        }

        if ($threads.Count -eq 0) {
            throw 'Package manifest does not list any chats.'
        }

        foreach ($thread in $threads) {
            $threadId = [string]$thread.threadId
            $sessionRelativePath = [string]$thread.sessionRelativePath
            if ([string]::IsNullOrWhiteSpace($threadId)) {
                throw 'Package manifest is missing threadId'
            }
            if ([string]::IsNullOrWhiteSpace($sessionRelativePath) -or -not (Test-CodexSafeRelativePath -RelativePath $sessionRelativePath)) {
                throw 'Package manifest has an unsafe session path'
            }
            if (-not ($sessionRelativePath -like 'sessions\*' -or $sessionRelativePath -like 'sessions/*')) {
                throw 'Package session path must be under sessions'
            }

            $stagedSessionPath = Join-Path $stageRoot $sessionRelativePath
            if (-not (Test-Path -LiteralPath $stagedSessionPath)) {
                throw "Package is missing session file: $sessionRelativePath"
            }
        }

        $attachmentsManifestPath = Join-Path $stageRoot 'attachments-manifest.json'
        $attachmentEntries = @()
        if (Test-Path -LiteralPath $attachmentsManifestPath) {
            $attachmentsManifest = Read-CodexUtf8Text -Path $attachmentsManifestPath | ConvertFrom-Json
            if ($attachmentsManifest.attachments) {
                $attachmentEntries = @($attachmentsManifest.attachments)
            }
        }

        New-Item -ItemType Directory -Path $CodexHome -Force | Out-Null
        $copiedSessions = @()
        foreach ($thread in $threads) {
            $sessionRelativePath = [string]$thread.sessionRelativePath
            $stagedSessionPath = Join-Path $stageRoot $sessionRelativePath
            $targetSessionPath = Join-Path $CodexHome $sessionRelativePath
            New-Item -ItemType Directory -Path (Split-Path -Parent $targetSessionPath) -Force | Out-Null
            Copy-Item -LiteralPath $stagedSessionPath -Destination $targetSessionPath -Force
            $copiedSessions += $targetSessionPath
        }

        $attachmentPathMapsByThread = @{}
        $importedAttachmentCount = 0
        foreach ($attachment in $attachmentEntries) {
            $threadId = [string]$attachment.threadId
            $originalPath = [string]$attachment.originalPath
            $packageRelativePath = [string]$attachment.packageRelativePath
            if ([string]::IsNullOrWhiteSpace($threadId) -or
                [string]::IsNullOrWhiteSpace($originalPath) -or
                [string]::IsNullOrWhiteSpace($packageRelativePath) -or
                -not (Test-CodexSafeRelativePath -RelativePath $packageRelativePath)) {
                continue
            }

            $stagedAttachmentPath = Join-Path $stageRoot $packageRelativePath
            if (-not (Test-Path -LiteralPath $stagedAttachmentPath -PathType Leaf)) {
                continue
            }

            $targetAttachmentDir = Join-Path (Join-Path $CodexHome 'imported-attachments') $threadId
            New-Item -ItemType Directory -Path $targetAttachmentDir -Force | Out-Null
            $targetAttachmentPath = Join-Path $targetAttachmentDir ([System.IO.Path]::GetFileName($packageRelativePath))
            Copy-Item -LiteralPath $stagedAttachmentPath -Destination $targetAttachmentPath -Force
            $importedAttachmentCount += 1

            if (-not $attachmentPathMapsByThread.ContainsKey($threadId)) {
                $attachmentPathMapsByThread[$threadId] = @{}
            }
            $attachmentPathMapsByThread[$threadId][$originalPath] = $targetAttachmentPath
        }

        for ($i = 0; $i -lt $threads.Count; $i++) {
            $threadId = [string]$threads[$i].threadId
            if ($attachmentPathMapsByThread.ContainsKey($threadId)) {
                Update-CodexSessionAttachmentPaths -SessionPath $copiedSessions[$i] -PathMap $attachmentPathMapsByThread[$threadId]
            }
        }

        $indexPath = Join-Path $CodexHome 'session_index.jsonl'
        $backupPath = $null
        $existingLines = @()
        if (Test-Path -LiteralPath $indexPath) {
            $backupPath = Join-Path $CodexHome ("session_index.jsonl.bak-{0}" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
            Copy-Item -LiteralPath $indexPath -Destination $backupPath -Force
            $existingLines = Read-CodexUtf8Lines -Path $indexPath
        }

        $newIndexLines = @(Read-CodexUtf8Lines -Path $indexEntryPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        $importThreadIds = @($threads | ForEach-Object { [string]$_.threadId })
        $mergedLines = @()
        foreach ($line in $existingLines) {
            if ([string]::IsNullOrWhiteSpace($line)) {
                continue
            }

            $keepLine = $true
            try {
                $parsed = $line | ConvertFrom-Json
                if ($importThreadIds -contains [string]$parsed.id) {
                    $keepLine = $false
                }
            }
            catch {
                $keepLine = $true
            }

            if ($keepLine) {
                $mergedLines += $line
            }
        }
        $mergedLines += $newIndexLines

        Write-CodexUtf8Lines -Path $indexPath -Value $mergedLines
        $desktopSync = Sync-CodexDesktopState -CodexHome $CodexHome -Threads $threads -SessionPaths $copiedSessions

        return [pscustomobject]@{
            ThreadId = [string]$threads[0].threadId
            ThreadName = [string]$threads[0].threadName
            ThreadCount = $threads.Count
            SessionPath = $copiedSessions[0]
            SessionPaths = $copiedSessions
            IndexPath = $indexPath
            BackupPath = $backupPath
            AttachmentCount = $importedAttachmentCount
            DesktopSync = $desktopSync
        }
    }
    finally {
        if (Test-Path -LiteralPath $stageRoot) {
            Remove-Item -LiteralPath $stageRoot -Recurse -Force
        }
    }
}

Export-ModuleMember -Function Get-CodexSessionIndexEntries, Get-CodexDesktopThreadEntries, Get-CodexChatThreadEntries, Get-CodexChatThreadDetail, Get-CodexChatThreadAttachmentEntries, Find-CodexSessionFile, Export-CodexChatThread, Export-CodexChatThreads, Import-CodexChatThreadPackage

