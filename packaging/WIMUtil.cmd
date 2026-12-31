@echo off
setlocal
set "APP_DIR=%~dp0"

powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%APP_DIR%src\WIMUtil.ps1" -ConfigUrl "%APP_DIR%config\wimutil-settings.json"
if errorlevel 1 (
    echo.
    echo WIMUtil exited with an error. Press any key to close.
    pause >nul
)

endlocal