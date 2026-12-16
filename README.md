# Windows 11 One-Click Kiosk Mode Setup (`https://orderlycloud.com`)

A production-ready automation package that configures a Windows 11 PC to boot directly into `"Kiosk User"` and launch `https://orderlycloud.com` in locked full-screen kiosk mode.

---

## Included Files
- **`enable_windows_kiosk.exe`** — Standalone one-click `.exe` installer (no external dependencies needed).
- **`disable_windows_kiosk.exe`** — Standalone one-click `.exe` removal/reset utility.
- **`enable_windows_kiosk.bat`** — One-click double-clickable `.bat` installer (self-elevates via UAC).
- **`Configure-Kiosk.ps1`** — Modular PowerShell script handling `"Kiosk User"` creation, Windows edition checks, browser kiosk provisioning, and logging.
- **`disable_windows_kiosk.bat`** — One-click `.bat` kiosk mode removal and reset utility.
- **`README.md`** — Setup, testing, and exit instructions.

---

## 1. Quick Setup & Testing
1. *(Optional)* Open `enable_windows_kiosk.bat` in Notepad if you want to customize `KIOSK_URL`, `BROWSER_CHOICE` (`Edge` or `Chrome`), `KIOSK_PASSWORD`, or `INACTIVITY_TIMEOUT_MINUTES`. By default it is pre-configured for:
   - **User:** `"Kiosk User"` (passwordless, password never expires)
   - **URL:** `https://orderlycloud.com/signin?redirect=%2Fkiosk`
   - **Browser:** `Edge` (`DigitalSignage` full-screen mode)
   - **Inactivity Timeout:** `0` (`Never`)
2. Double-click **`enable_windows_kiosk.bat`** (or **`enable_windows_kiosk.exe`**) and approve the **UAC Administrator** prompt.
3. Review the color-coded status output (also saved to `C:\KioskSetup\setup.log`).
4. When prompted at the end, type **`Y`** and press **Enter** to restart the PC immediately and verify that Windows auto-logs into `"Kiosk User"` and opens `https://orderlycloud.com` in full-screen kiosk mode.

> **Windows Edition Note:** Assigned Access requires **Windows 11 Pro, Enterprise, or Education**. If an unsupported edition (such as Windows 11 Home) is detected, the script logs a warning and falls back to per-user browser Shell replacement.

---

## 2. How to Exit Kiosk Mode (`Ctrl + Alt + Delete`)
While inside the locked Kiosk Mode screen:
1. Press **`Ctrl + Alt + Delete`** on your keyboard.
2. Click **Sign out** (or **Switch user**) to return to the Windows Sign-in screen.
   *(If `AutoAdminLogon` immediately begins signing `"Kiosk User"` back in, hold **`Shift`** while clicking **Sign out** or **Power → Restart** until the login screen appears.)*
3. Select your regular **Administrator** account and sign in.

---

## 3. Removing / Reverting Kiosk Mode
1. From your **Administrator** account, double-click **`disable_windows_kiosk.bat`** (or **`disable_windows_kiosk.exe`**) and approve the UAC prompt.
2. Choose **`Y`** or **`N`** when asked whether to delete the `"Kiosk User"` local account.
3. Choose **`Y`** to restart the PC back into normal Windows 11 mode.
