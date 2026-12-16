@echo off
setlocal EnableExtensions DisableDelayedExpansion

:: ============================================================================
:: PRE-CONFIGURED KIOSK PARAMETERS - EDIT IF NEEDED
:: ============================================================================
set "KIOSK_USER=Kiosk User"
set "KIOSK_PASSWORD="
set "KIOSK_URL=https://orderlycloud.com/signin?redirect=%%2Fkiosk"
set "BROWSER_CHOICE=Edge"
set "KIOSK_MODE_TYPE=DigitalSignage"
set "INACTIVITY_TIMEOUT_MINUTES=0"
set "LOG_PATH=C:\KioskSetup\setup.log"
:: ============================================================================

title Windows 11 One-Click Kiosk Setup

:: Self-elevate via UAC if not running as Administrator
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo [INFO] Requesting Administrator privileges via UAC...
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

cd /d "%~dp0"

echo ============================================================================
echo   WINDOWS 11 ONE-CLICK KIOSK MODE SETUP
echo ============================================================================
echo   Kiosk User        : "%KIOSK_USER%"
echo   Target URL        : %KIOSK_URL%
echo   Browser           : %BROWSER_CHOICE%
echo   Mode Type         : %KIOSK_MODE_TYPE%
echo   Inactivity Timeout: %INACTIVITY_TIMEOUT_MINUTES% min (0 = Never)
echo   Log File          : %LOG_PATH%
echo ============================================================================
echo.

if not exist "%~dp0Configure-Kiosk.ps1" (
    echo [ERROR] Configure-Kiosk.ps1 not found in "%~dp0".
    pause
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Configure-Kiosk.ps1" ^
    -KioskUser "%KIOSK_USER%" ^
    -KioskPassword "%KIOSK_PASSWORD%" ^
    -KioskUrl "%KIOSK_URL%" ^
    -BrowserChoice "%BROWSER_CHOICE%" ^
    -KioskModeType "%KIOSK_MODE_TYPE%" ^
    -InactivityTimeoutMinutes %INACTIVITY_TIMEOUT_MINUTES% ^
    -LogPath "%LOG_PATH%"

if %errorlevel% neq 0 (
    echo.
    echo [ERROR] Kiosk setup failed. Check "%LOG_PATH%" for details.
    pause
    exit /b %errorlevel%
)

echo.
:ASK_REBOOT
set "REBOOT_CHOICE="
set /p "REBOOT_CHOICE=Setup complete! Restart the PC now to test Kiosk Mode? (Y/N): "
if /i "%REBOOT_CHOICE%"=="Y" (
    echo [INFO] Restarting PC in 5 seconds...
    shutdown /r /t 5 /f
    exit /b 0
) else if /i "%REBOOT_CHOICE%"=="N" (
    echo [INFO] Please restart manually when ready to enter Kiosk Mode.
    pause
    exit /b 0
) else (
    echo Please enter Y or N.
    goto :ASK_REBOOT
)
