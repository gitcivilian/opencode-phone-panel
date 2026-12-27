@echo off
start "OpenCode Phone Panel" powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy RemoteSigned -STA -File "%~dp0PhonePanel.ps1"
