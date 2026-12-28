@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0SpaceScout.ps1" -Path C:\ -Report "%~dp0report.html"
if exist "%~dp0report.html" start "" "%~dp0report.html"
pause
