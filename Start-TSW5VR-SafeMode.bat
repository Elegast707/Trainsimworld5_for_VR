@echo off
rem Safe mode: VR and hand tracking, but no gloves are spawned.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0launcher\Launch-TSW5VR.ps1" -SafeMode %*
pause
