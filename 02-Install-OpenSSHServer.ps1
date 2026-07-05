#Requires -RunAsAdministrator

<#
.SYNOPSIS
    Installs and configures the OpenSSH Server feature for remote administration.

.DESCRIPTION
    Installs the OpenSSH.Server Windows capability, sets the sshd service to start
    automatically, sets PowerShell as the default shell for SSH sessions, widens the
    built-in firewall rule to all network profiles (needed when the host is on a
    DomainAuthenticated network rather than "Private"), and optionally deploys a
    public key for members of the local Administrators group.

.PARAMETER PublicKeyPath
    Path to a public key file (e.g. id_rsa.pub / id_ed25519.pub) to install into
    administrators_authorized_keys. If omitted, key deployment is skipped.

.PARAMETER DefaultShellPath
    Path to the executable used as the default shell for SSH sessions.

.EXAMPLE
    .\02-Install-OpenSSHServer.ps1 -PublicKeyPath "C:\keys\admin_id_ed25519.pub"

.NOTES
    Administrator public keys must go into administrators_authorized_keys (not the
    per-user .ssh\authorized_keys) because members of BUILTIN\Administrators are
    special-cased by the OpenSSH Windows port.
#>
[CmdletBinding()]
param(
    [Parameter()]
    [string]$PublicKeyPath,

    [Parameter()]
    [string]$DefaultShellPath = "C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe"
)

$ErrorActionPreference = "Stop"

Write-Host "Installing OpenSSH.Server capability..."
$capability = Get-WindowsCapability -Online -Name "OpenSSH.Server~~~~0.0.1.0"
if ($capability.State -ne "Installed") {
    Add-WindowsCapability -Online -Name "OpenSSH.Server~~~~0.0.1.0" | Out-Null
}

Write-Host "Configuring sshd service to start automatically..."
Set-Service -Name sshd -StartupType Automatic
Start-Service sshd

Write-Host "Setting PowerShell as the default shell for SSH sessions..."
$sshRegPath = "HKLM:\SOFTWARE\OpenSSH"
if (-not (Test-Path $sshRegPath)) {
    New-Item -Path $sshRegPath -Force | Out-Null
}
New-ItemProperty -Path $sshRegPath -Name DefaultShell `
    -Value $DefaultShellPath -PropertyType String -Force | Out-Null

Write-Host "Extending firewall rule to all network profiles..."
Set-NetFirewallRule -DisplayName "OpenSSH SSH Server (sshd)" -Profile Any

if ($PublicKeyPath) {
    if (-not (Test-Path $PublicKeyPath)) {
        throw "Public key file not found: $PublicKeyPath"
    }

    Write-Host "Deploying administrator public key from '$PublicKeyPath'..."
    $keyContent = Get-Content -Path $PublicKeyPath -Raw
    $authorizedKeysPath = "C:\ProgramData\ssh\administrators_authorized_keys"

    Add-Content -Path $authorizedKeysPath -Value $keyContent.TrimEnd() -Encoding UTF8

    # Lock down permissions: strip inheritance, grant only SYSTEM + Administrators full control
    $acl = Get-Acl $authorizedKeysPath
    $acl.SetAccessRuleProtection($true, $false)
    $acl.Access | ForEach-Object { $acl.RemoveAccessRule($_) } | Out-Null
    $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule(
        "NT AUTHORITY\SYSTEM", "FullControl", "Allow")))
    $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule(
        "BUILTIN\Administrators", "FullControl", "Allow")))
    Set-Acl $authorizedKeysPath $acl

    Restart-Service sshd
    Write-Host "Public key installed and sshd restarted."
} else {
    Write-Host "No -PublicKeyPath supplied; skipping administrator key deployment." -ForegroundColor Yellow
}

Write-Host "OpenSSH Server setup complete."
