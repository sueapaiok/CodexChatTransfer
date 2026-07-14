# Codex Chat Transfer GitHub Updates

This app can update from a GitHub Release asset named `latest.json`.

## User-side config

Put this file next to `CodexChatTransfer.exe`:

```json
{
  "updateUrl": "https://github.com/sueapaiok/CodexChatTransfer/releases/latest/download/latest.json"
}
```

Use your GitHub repository:

```json
{
  "updateUrl": "https://github.com/sueapaiok/CodexChatTransfer/releases/latest/download/latest.json"
}
```

## Release assets

Each GitHub release should include:

```text
CodexChatTransfer-<version>.zip
latest.json
```

`latest.json` should look like:

```json
{
  "version": "0.1.2",
  "url": "https://github.com/sueapaiok/CodexChatTransfer/releases/download/v0.1.2/CodexChatTransfer-0.1.2.zip",
  "notes": "Release notes shown in the updater.",
  "sha256": "zip-sha256-hash"
}
```

The zip must contain these files at its root:

```text
CodexChatTransfer.exe
CodexChatTransfer.Cli.ps1
CodexChatTransfer.psm1
```

## Option A: GitHub Actions

Copy this repository to GitHub with `.github/workflows/codex-chat-transfer-release.yml`.

To publish a release:

1. Open the repository on GitHub.
2. Go to `Actions`.
3. Select `Codex Chat Transfer Release`.
4. Click `Run workflow`.
5. Enter a version like `0.1.2`.
6. Enter release notes.
7. Run it.

The workflow builds the app, creates the zip, creates `latest.json`, and uploads both to the GitHub release.

## Option B: Local build, manual upload

Run:

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\Build-CodexChatTransferGitHubRelease.ps1 -Version 0.1.2 -Owner OWNER -Repo REPO -Notes "Release notes"
```

Upload the generated files from:

```text
tools\release-0.1.2\
```

to a GitHub release tagged:

```text
v0.1.2
```

## Update behavior

The app:

1. Downloads `latest.json`.
2. Compares `version` with the current app version.
3. Asks the user to confirm.
4. Downloads the zip.
5. Verifies `sha256` when present.
6. Replaces the three app files.
7. Restarts.
