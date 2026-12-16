@echo off
setlocal EnableExtensions DisableDelayedExpansion

:: ============================================================================
:: CONFIGURATION - MUST MATCH enable_windows_kiosk.bat
:: ============================================================================
set "KIOSK_USER=Kiosk User"
set "LOG_PATH=C:\KioskSetup\setup.log"
:: ============================================================================

title Windows 11 Kiosk Mode Removal / Reset

:: Self-elevate via UAC if not running as Administrator
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo [INFO] Requesting Administrator privileges via UAC...
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

cd /d "%~dp0"

echo ============================================================================
echo   WINDOWS 11 KIOSK MODE REMOVAL ^& RESET
echo ============================================================================
echo   Target Kiosk User: "%KIOSK_USER%"
echo   Log File         : %LOG_PATH%
echo ============================================================================
echo.

if not exist "%~dp0Configure-Kiosk.ps1" (
    echo [ERROR] Configure-Kiosk.ps1 not found in "%~dp0".
    pause
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Configure-Kiosk.ps1" ^
    -KioskUser "%KIOSK_USER%" ^
    -LogPath "%LOG_PATH%" ^
    -Revert

if %errorlevel% neq 0 (
    echo.
    echo [ERROR] Kiosk removal encountered an error. Check "%LOG_PATH%" for details.
    pause
    exit /b %errorlevel%
)

echo.
:ASK_DELETE_USER
set "DEL_CHOICE="
set /p "DEL_CHOICE=Do you also want to DELETE local user '%KIOSK_USER%'? (Y/N): "
if /i "%DEL_CHOICE%"=="Y" (
    echo [INFO] Removing local user "%KIOSK_USER%"...
    net user "%KIOSK_USER%" /delete
) else if /i "%DEL_CHOICE%"=="N" (
    echo [INFO] Keeping local user "%KIOSK_USER%".
) else (
    echo Please enter Y or N.
    goto :ASK_DELETE_USER
)

echo.
:ASK_REBOOT
set "REBOOT_CHOICE="
set /p "REBOOT_CHOICE=Restart the PC now to return to normal Windows 11 mode? (Y/N): "
if /i "%REBOOT_CHOICE%"=="Y" (
    echo [INFO] Restarting PC in 5 seconds...
    shutdown /r /t 5 /f
    exit /b 0
) else if /i "%REBOOT_CHOICE%"=="N" (
    echo [INFO] Please restart manually for all changes to take effect.
    pause
    exit /b 0
) else (
    echo Please enter Y or N.
    goto :ASK_REBOOT
)
