<#
.SYNOPSIS
    Modular Windows 11 Kiosk Mode provisioning and revert script.
.DESCRIPTION
    Creates/configures local user "Kiosk User", configures Windows Assigned Access
    or per-user browser kiosk shell for Microsoft Edge or Google Chrome, applies
    AutoAdminLogon, and logs all actions with color-coded output to C:\KioskSetup\setup.log.
    Supports -Revert to cleanly restore normal Windows 11 mode.
#>

[CmdletBinding()]
param(
    [string]$KioskUser = "Kiosk User",
    [string]$KioskPassword = "",
    [string]$KioskUrl = "https://orderlycloud.com/signin?redirect=%2Fkiosk",
    [ValidateSet("Edge", "Chrome")]
    [string]$BrowserChoice = "Edge",
    [ValidateSet("DigitalSignage", "PublicBrowsing")]
    [string]$KioskModeType = "DigitalSignage",
    [int]$InactivityTimeoutMinutes = 0,
    [string]$LogPath = "C:\KioskSetup\setup.log",
    [switch]$Revert
)

$ErrorActionPreference = "Stop"

# Strip accidental surrounding quotes passed from batch
$KioskUser     = $KioskUser.Trim().Trim('"')
$KioskPassword = $KioskPassword.Trim().Trim('"')
$KioskUrl      = $KioskUrl.Trim().Trim('"')
$BrowserChoice = $BrowserChoice.Trim().Trim('"')
$KioskModeType = $KioskModeType.Trim().Trim('"')

# Ensure log directory exists
$logDir = Split-Path -Path $LogPath -Parent
if ($logDir -and -not (Test-Path -LiteralPath $logDir)) {
    New-Item -Path $logDir -ItemType Directory -Force | Out-Null
}

function Write-Log {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message,
        [ValidateSet("INFO", "SUCCESS", "WARNING", "ERROR")]
        [string]$Level = "INFO"
    )
    $ts = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $line = "[$ts][$Level] $Message"
    $color = switch ($Level) {
        "INFO"    { "Cyan" }
        "SUCCESS" { "Green" }
        "WARNING" { "Yellow" }
        "ERROR"   { "Red" }
    }
    Write-Host $line -ForegroundColor $color
    Add-Content -LiteralPath $LogPath -Value $line -Encoding UTF8
}

function Assert-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw "Administrator privileges are required. Please run via enable_windows_kiosk.bat or disable_windows_kiosk.bat."
    }
}

function Set-RegistryValue {
    param(
        [string]$Path,
        [string]$Name,
        $Value,
        [Microsoft.Win32.RegistryValueKind]$Type = [Microsoft.Win32.RegistryValueKind]::DWord
    )
    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -Path $Path -Force | Out-Null
    }
    New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType $Type -Force | Out-Null
}

# P/Invoke helper to initialize a user profile (creates NTUSER.DAT) before first interactive login
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Text;

public class KioskUserEnv {
    [DllImport("userenv.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern int CreateProfile(
        string pszUserSid,
        string pszUserName,
        StringBuilder pszProfilePath,
        uint cchProfilePath
    );
}
"@

function Test-WindowsEditionSupported {
    $os = Get-CimInstance -ClassName Win32_OperatingSystem
    $caption = $os.Caption
    $editionId = (Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion" -Name "EditionID" -ErrorAction SilentlyContinue).EditionID
    Write-Log "Detected OS: $caption (EditionID: $editionId)" "INFO"

    $supported = @("Professional", "ProfessionalWorkstation", "ProfessionalEducation", "Enterprise", "EnterpriseS", "Education", "IoTEnterprise", "IoTEnterpriseS")
    if ($supported -contains $editionId -or $caption -match "Pro|Enterprise|Education") {
        Write-Log "Windows edition supports Assigned Access / Kiosk Mode." "SUCCESS"
        return $true
    } else {
        Write-Log "Unsupported Windows edition detected ($caption / $editionId). Windows Assigned Access requires Windows 11 Pro, Enterprise, or Education (not Home). Falling back to Shell/AutoLogon mode if Assigned Access fails." "WARNING"
        return $false
    }
}

function Get-OrCreateKioskProfileHive {
    param([string]$UserName)
    $kioskSid = (New-Object System.Security.Principal.NTAccount($UserName)).Translate([System.Security.Principal.SecurityIdentifier]).Value
    $profileRegPath = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$kioskSid"

    if (-not (Test-Path -LiteralPath $profileRegPath)) {
        Write-Log "Initializing user profile for '$UserName'..." "INFO"
        $sb = New-Object System.Text.StringBuilder 260
        $hr = [KioskUserEnv]::CreateProfile($kioskSid, $UserName, $sb, [uint32]$sb.Capacity)
        if ($hr -ne 0 -and $hr -ne -2147024713) { # S_OK or ERROR_ALREADY_EXISTS
            throw "CreateProfile failed with HRESULT 0x$($hr.ToString('X8'))."
        }
    }

    $profileImagePath = (Get-ItemProperty -LiteralPath $profileRegPath -Name "ProfileImagePath").ProfileImagePath
    $ntuserDatPath = Join-Path $profileImagePath "NTUSER.DAT"
    if (-not (Test-Path -LiteralPath $ntuserDatPath)) {
        throw "NTUSER.DAT not found at '$ntuserDatPath'."
    }
    return @{ Sid = $kioskSid; HivePath = $ntuserDatPath }
}

function Set-KioskUserShell {
    param(
        [string]$UserName,
        [string]$ShellCommand
    )
    $info = Get-OrCreateKioskProfileHive -UserName $UserName
    $sid = $info.Sid
    $hivePath = $info.HivePath
    $loaded = $false

    if (Test-Path "Registry::HKEY_USERS\$sid") {
        $root = "Registry::HKEY_USERS\$sid"
    } else {
        $tempHive = "KioskUserTempHive"
        $out = & reg.exe load "HKU\$tempHive" "$hivePath" 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "Failed to load NTUSER.DAT: $out"
        }
        $loaded = $true
        $root = "Registry::HKEY_USERS\$tempHive"
    }

    try {
        $winlogonUser = "$root\Software\Microsoft\Windows NT\CurrentVersion\Winlogon"
        if ([string]::IsNullOrWhiteSpace($ShellCommand)) {
            Remove-ItemProperty -Path $winlogonUser -Name "Shell" -ErrorAction SilentlyContinue
            Write-Log "Cleared custom Winlogon Shell for '$UserName'." "INFO"
        } else {
            Set-RegistryValue -Path $winlogonUser -Name "Shell" -Value $ShellCommand -Type String
            Write-Log "Set custom Winlogon Shell for '$UserName': $ShellCommand" "SUCCESS"
        }
    } finally {
        if ($loaded) {
            [gc]::Collect()
            [gc]::WaitForPendingFinalizers()
            Start-Sleep -Milliseconds 300
            & reg.exe unload "HKU\$tempHive" | Out-Null
        }
    }
}

function Invoke-KioskSetup {
    Write-Log "=== Starting Windows 11 Kiosk Setup ===" "INFO"
    Write-Log "Kiosk User: '$KioskUser' | URL: '$KioskUrl' | Browser: $BrowserChoice | Mode: $KioskModeType | Inactivity Timeout: $InactivityTimeoutMinutes min" "INFO"

    $null = Test-WindowsEditionSupported

    # 1. Create or verify local user "Kiosk User"
    Write-Log "Checking local user account '$KioskUser'..." "INFO"
    $existingUser = Get-LocalUser -Name $KioskUser -ErrorAction SilentlyContinue
    if (-not $existingUser) {
        if ([string]::IsNullOrEmpty($KioskPassword)) {
            New-LocalUser -Name $KioskUser `
                -NoPassword `
                -AccountNeverExpires `
                -UserMayNotChangePassword `
                -Description "Windows 11 Self-Service Kiosk Account" | Out-Null
            Set-LocalUser -Name $KioskUser -PasswordNeverExpires $true | Out-Null
        } else {
            $secPwd = ConvertTo-SecureString $KioskPassword -AsPlainText -Force
            New-LocalUser -Name $KioskUser `
                -Password $secPwd `
                -PasswordNeverExpires `
                -AccountNeverExpires `
                -UserMayNotChangePassword `
                -Description "Windows 11 Self-Service Kiosk Account" | Out-Null
        }
        Write-Log "Created local user '$KioskUser' (PasswordNeverExpires = True)." "SUCCESS"
    } else {
        if (-not [string]::IsNullOrEmpty($KioskPassword)) {
            $secPwd = ConvertTo-SecureString $KioskPassword -AsPlainText -Force
            Set-LocalUser -Name $KioskUser -Password $secPwd -PasswordNeverExpires $true -AccountNeverExpires -UserMayChangePassword $false | Out-Null
        } else {
            Set-LocalUser -Name $KioskUser -PasswordNeverExpires $true -AccountNeverExpires -UserMayChangePassword $false | Out-Null
        }
        Enable-LocalUser -Name $KioskUser | Out-Null
        Write-Log "Local user '$KioskUser' already exists; ensured enabled and PasswordNeverExpires = True." "INFO"
    }

    # Ensure membership in standard local Users group only
    $usersMembers = Get-LocalGroupMember -Group "Users" -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name
    if ($usersMembers -notcontains "$env:COMPUTERNAME\$KioskUser") {
        Add-LocalGroupMember -Group "Users" -Member $KioskUser -ErrorAction SilentlyContinue
    }
    $adminMembers = Get-LocalGroupMember -Group "Administrators" -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name
    if ($adminMembers -contains "$env:COMPUTERNAME\$KioskUser") {
        Remove-LocalGroupMember -Group "Administrators" -Member $KioskUser -ErrorAction SilentlyContinue
        Write-Log "Removed '$KioskUser' from Administrators group for security." "WARNING"
    }
    Write-Log "Verified '$KioskUser' is in standard 'Users' group." "SUCCESS"

    # 2. Configure Auto-Logon & Wait-for-Network in Winlogon
    Write-Log "Configuring AutoAdminLogon for '$KioskUser'..." "INFO"
    $winlogonHKLM = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon"
    Set-RegistryValue -Path $winlogonHKLM -Name "AutoAdminLogon" -Value "1" -Type String
    Set-RegistryValue -Path $winlogonHKLM -Name "DefaultUserName" -Value $KioskUser -Type String
    Set-RegistryValue -Path $winlogonHKLM -Name "DefaultPassword" -Value $KioskPassword -Type String
    Set-RegistryValue -Path $winlogonHKLM -Name "DefaultDomainName" -Value $env:COMPUTERNAME -Type String
    Remove-ItemProperty -Path $winlogonHKLM -Name "AutoLogonCount" -ErrorAction SilentlyContinue

    $winlogonPolicy = "HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\CurrentVersion\Winlogon"
    Set-RegistryValue -Path $winlogonPolicy -Name "SyncForegroundPolicy" -Value 1 -Type DWord
    Write-Log "Auto-login and Wait-for-Network configured for '$KioskUser'." "SUCCESS"

    # 3. Configure Browser Kiosk (Per-User Winlogon Shell for Chromium Edge / Chrome)
    # Clear any legacy AssignedAccess binding (legacy Microsoft.MicrosoftEdge UWP AUMID fails on Windows 11)
    Import-Module AssignedAccess -ErrorAction SilentlyContinue
    if (Get-Command Clear-AssignedAccess -ErrorAction SilentlyContinue) {
        Clear-AssignedAccess -ErrorAction SilentlyContinue
    }

    # Enable per-user Shell resolution (Admin falls back to explorer.exe; Kiosk User launches kiosk browser)
    $iniShellPath = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\IniFileMapping\system.ini\boot"
    Set-RegistryValue -Path $iniShellPath -Name "Shell" -Value "USR:Software\Microsoft\Windows NT\CurrentVersion\Winlogon" -Type String

    if ($BrowserChoice -eq "Edge") {
        $edgePol = "HKLM:\SOFTWARE\Policies\Microsoft\Edge"
        Remove-ItemProperty -Path $edgePol -Name "KioskModeEnabled" -ErrorAction SilentlyContinue
        Remove-ItemProperty -Path $edgePol -Name "KioskModeURL" -ErrorAction SilentlyContinue
        Remove-ItemProperty -Path $edgePol -Name "RestoreOnStartup" -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath "$edgePol\RestoreOnStartupURLs") {
            Remove-Item -LiteralPath "$edgePol\RestoreOnStartupURLs" -Recurse -Force -ErrorAction SilentlyContinue
        }
        Set-RegistryValue -Path $edgePol -Name "InPrivateModeAvailability" -Value 1 -Type DWord
        Set-RegistryValue -Path $edgePol -Name "DeveloperToolsAvailability" -Value 2 -Type DWord
        Set-RegistryValue -Path $edgePol -Name "BrowserSignin" -Value 0 -Type DWord
        Set-RegistryValue -Path $edgePol -Name "HideFirstRunExperience" -Value 1 -Type DWord
        Write-Log "Applied Microsoft Edge Kiosk policies." "SUCCESS"

        $browserExe = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
        if (-not $browserExe) {
            throw "Microsoft Edge executable (msedge.exe) not found."
        }
        $edgeTypeFlag = if ($KioskModeType -eq "DigitalSignage") { "fullscreen" } else { "public-browsing" }
        $timeoutFlag = if ($InactivityTimeoutMinutes -gt 0) { " --kiosk-idle-timeout-minutes=$InactivityTimeoutMinutes" } else { "" }
        $browserArgs = "--kiosk `"$KioskUrl`" --edge-kiosk-type=$edgeTypeFlag --no-first-run --no-default-browser-check --disable-session-crashed-bubble --disable-gpu-compositing --disable-pinch$timeoutFlag"
    } elseif ($BrowserChoice -eq "Chrome") {
        $browserExe = @("$env:ProgramFiles\Google\Chrome\Application\chrome.exe", "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe") | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
        if (-not $browserExe) {
            throw "Google Chrome is not installed at standard Program Files paths. Install Chrome or set BROWSER_CHOICE=Edge."
        }

        $chromePol = "HKLM:\SOFTWARE\Policies\Google\Chrome"
        Set-RegistryValue -Path $chromePol -Name "DeveloperToolsAvailability" -Value 2 -Type DWord
        Set-RegistryValue -Path $chromePol -Name "IncognitoModeAvailability" -Value 1 -Type DWord
        Set-RegistryValue -Path $chromePol -Name "BrowserSignin" -Value 0 -Type DWord

        $browserArgs = "--kiosk `"$KioskUrl`" --no-first-run --no-default-browser-check --disable-session-crashed-bubble --disable-gpu-compositing --disable-pinch --overscroll-history-navigation=0"
    }

    # Create network-wait + watchdog launcher script in C:\KioskSetup so the browser never opens to a blank/offline white screen
    $launcherPath = "C:\KioskSetup\Launch-KioskBrowser.ps1"
    $targetHost = ([Uri]$KioskUrl).Host
    $targetPort = ([Uri]$KioskUrl).Port
    if ($targetPort -le 0) { $targetPort = 443 }

    $launcherContent = @"
`$ErrorActionPreference = 'SilentlyContinue'
# Wait up to 30 seconds for Wi-Fi / LAN & DNS before launching browser
for (`$i = 0; `$i -lt 30; `$i++) {
    try {
        `$tcp = New-Object System.Net.Sockets.TcpClient
        `$ar = `$tcp.BeginConnect('$targetHost', $targetPort, `$null, `$null)
        if (`$ar.AsyncWaitHandle.WaitOne(1000, `$false) -and `$tcp.Connected) {
            `$tcp.Close()
            break
        }
        `$tcp.Close()
    } catch {}
    Start-Sleep -Seconds 1
}

while (`$true) {
    `$p = Start-Process -FilePath '$browserExe' -ArgumentList '$($browserArgs -replace "'", "''")' -PassThru
    if (`$p) { `$p.WaitForExit() }
    Start-Sleep -Seconds 2
}
"@
    Set-Content -LiteralPath $launcherPath -Value $launcherContent -Encoding UTF8
    $shellCmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$launcherPath`""
    Set-KioskUserShell -UserName $KioskUser -ShellCommand $shellCmd
    Write-Log "Configured $BrowserChoice full-screen kiosk launcher for '$KioskUser' ($KioskUrl)." "SUCCESS"

    Write-Log "=== Windows 11 Kiosk Setup Completed Successfully ===" "SUCCESS"
}

function Invoke-KioskRevert {
    Write-Log "=== Starting Windows 11 Kiosk Mode Removal ===" "INFO"

    # 1. Clear Assigned Access
    Import-Module AssignedAccess -ErrorAction SilentlyContinue
    if (Get-Command Clear-AssignedAccess -ErrorAction SilentlyContinue) {
        Clear-AssignedAccess -ErrorAction SilentlyContinue
        Write-Log "Cleared Windows Assigned Access." "SUCCESS"
    }

    # 2. Remove AutoAdminLogon, SyncForegroundPolicy & restore IniFileMapping Shell
    $winlogonHKLM = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon"
    Remove-ItemProperty -Path $winlogonHKLM -Name "AutoAdminLogon" -ErrorAction SilentlyContinue
    Remove-ItemProperty -Path $winlogonHKLM -Name "DefaultPassword" -ErrorAction SilentlyContinue
    Remove-ItemProperty -Path $winlogonHKLM -Name "AutoLogonCount" -ErrorAction SilentlyContinue
    Remove-ItemProperty -Path $winlogonHKLM -Name "DefaultDomainName" -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $winlogonHKLM -Name "DefaultUserName" -Value "" -ErrorAction SilentlyContinue

    $winlogonPolicy = "HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\CurrentVersion\Winlogon"
    Remove-ItemProperty -Path $winlogonPolicy -Name "SyncForegroundPolicy" -ErrorAction SilentlyContinue

    $iniShellPath = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\IniFileMapping\system.ini\boot"
    Set-RegistryValue -Path $iniShellPath -Name "Shell" -Value "SYS:Microsoft\Windows NT\CurrentVersion\Winlogon" -Type String
    Write-Log "Restored normal Windows login screen and Shell mapping." "SUCCESS"

    # 3. Remove Browser Kiosk Policies
    foreach ($polPath in @("HKLM:\SOFTWARE\Policies\Microsoft\Edge", "HKLM:\SOFTWARE\Policies\Google\Chrome")) {
        if (Test-Path -LiteralPath $polPath) {
            Remove-Item -LiteralPath $polPath -Recurse -Force -ErrorAction SilentlyContinue
            Write-Log "Removed policy key: $polPath" "INFO"
        }
    }

    # 4. Clear custom shell on Kiosk User and remove launcher script
    if (Test-Path -LiteralPath "C:\KioskSetup\Launch-KioskBrowser.ps1") {
        Remove-Item -LiteralPath "C:\KioskSetup\Launch-KioskBrowser.ps1" -Force -ErrorAction SilentlyContinue
        Write-Log "Removed C:\KioskSetup\Launch-KioskBrowser.ps1." "INFO"
    }
    if (Get-LocalUser -Name $KioskUser -ErrorAction SilentlyContinue) {
        try {
            Set-KioskUserShell -UserName $KioskUser -ShellCommand ""
        } catch {
            Write-Log "Could not clean Kiosk User shell hive ($($_.Exception.Message))." "WARNING"
        }
    }

    Write-Log "=== Windows 11 Kiosk Mode Removal Completed ===" "SUCCESS"
}

function Write-Banner {
    Write-Host ""
    Write-Host "  ==========================================================================" -ForegroundColor Yellow
    Write-Host "                       ***  Created by MMH_MAHIN  ***" -ForegroundColor Magenta
    Write-Host "  ==========================================================================" -ForegroundColor Yellow
    Write-Host ""
}

try {
    Assert-Administrator
    if ($Revert) {
        Invoke-KioskRevert
    } else {
        Invoke-KioskSetup
    }
    Write-Banner
    exit 0
} catch {
    Write-Log $_.Exception.Message "ERROR"
    Write-Banner
    exit 1
}
