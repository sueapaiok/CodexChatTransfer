@echo off
set SCRIPT_DIR=%~dp0
if exist "%SCRIPT_DIR%CodexChatTransfer.exe" (
  start "" "%SCRIPT_DIR%CodexChatTransfer.exe" %*
) else (
  powershell -STA -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT_DIR%CodexChatTransfer.ps1" %*
)
