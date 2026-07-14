# Codex Chat Transfer

WPF utility for exporting, importing, and transferring local Codex chat history.

## Build

```powershell
dotnet build .\tools\CodexChatTransferWpf\CodexChatTransferWpf.csproj
```

## Test

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\CodexChatTransfer.Tests.ps1
```

## GitHub Release Updates

See:

```text
tools\GITHUB_UPDATE_SETUP.md
```

The app checks a GitHub Release `latest.json` file, downloads the release zip, verifies SHA-256, replaces the app files, and restarts.
