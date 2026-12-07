@echo off
setlocal
echo ============================================================
echo   Ollama -^> LM Studio Auto-Sync (Hardlink, 0 Extra-Speicher)
echo ============================================================
echo.
node "%~dp0sync_ollama_to_lmstudio.mjs" %*
echo.
pause
endlocal
