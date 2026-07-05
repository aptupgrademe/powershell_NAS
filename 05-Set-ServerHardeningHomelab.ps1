#Requires -RunAsAdministrator

<#
.SYNOPSIS
    Applies homelab server hardening and performance tuning.

.DESCRIPTION
    Sets a balanced power plan tuned for an always-on headless NAS/server, disables the
    Print Spooler (PrintNightmare and successors), disables LLMNR and NetBIOS-over-TCP/IP
    (reduces LAN MITM/relay attack surface), sets a fixed-size pagefile, tunes SMB server
    settings for multiple concurrent clients, and increases event log sizes.

.PARAMETER PagefileSizeMB
    Fixed initial and maximum pagefile size in MB, applied to C:\pagefile.sys.

.PARAMETER SmbCreditsMin
    Minimum SMB2 credits granted per client connection.

.PARAMETER SmbCreditsMax
    Maximum SMB2 credits granted per client connection.

.PARAMETER SecurityLogSizeMB
    Maximum size of the Security event log, in MB.

.PARAMETER SystemLogSizeMB
    Maximum size of the System event log, in MB.

.PARAMETER ApplicationLogSizeMB
    Maximum size of the Application event log, in MB.

.EXAMPLE
    .\05-Set-ServerHardeningHomelab.ps1

.NOTES
    The pagefile change only takes effect after a reboot. This script does not reboot
    automatically; reboot manually when convenient.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter()]
    [int]$PagefileSizeMB = 8192,

    [Parameter()]
    [int]$SmbCreditsMin = 128,

    [Parameter()]
    [int]$SmbCreditsMax = 2048,

    [Parameter()]
    [int]$SecurityLogSizeMB = 100,

    [Parameter()]
    [int]$SystemLogSizeMB = 50,

    [Parameter()]
    [int]$ApplicationLogSizeMB = 50
)

$ErrorActionPreference = "Stop"

Write-Host "Setting balanced power plan (scales CPU with load)..."
powercfg /setactive SCHEME_BALANCED
powercfg /change disk-timeout-ac 0     # never spin down SSDs
powercfg /change monitor-timeout-ac 1  # turn off display immediately (headless)

Write-Host "Disabling Print Spooler service (PrintNightmare and successors)..."
if ($PSCmdlet.ShouldProcess("Spooler", "Stop and disable service")) {
    Stop-Service Spooler -Force -ErrorAction SilentlyContinue
    Set-Service Spooler -StartupType Disabled
}

Write-Host "Disabling LLMNR (prevents MITM relay attacks on the LAN)..."
$llmnrPath = "HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient"
if (-not (Test-Path $llmnrPath)) { New-Item -Path $llmnrPath -Force | Out-Null }
Set-ItemProperty -Path $llmnrPath -Name "EnableMulticast" -Value 0 -Type DWord

Write-Host "Disabling NetBIOS over TCP/IP on all adapters..."
Get-WmiObject Win32_NetworkAdapterConfiguration |
    Where-Object { $null -ne $_.TcpipNetbiosOptions } |
    ForEach-Object { $_.SetTcpipNetbios(2) | Out-Null }

Write-Host "Setting fixed-size pagefile ($PagefileSizeMB MB) instead of auto-managed..."
if ($PSCmdlet.ShouldProcess("C:\pagefile.sys", "Set fixed size $PagefileSizeMB MB")) {
    $cs = Get-WmiObject Win32_ComputerSystem
    $cs.AutomaticManagedPagefile = $false
    $cs.Put() | Out-Null
    Set-ItemProperty `
        "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management" `
        -Name "PagingFiles" -Value "C:\pagefile.sys $PagefileSizeMB $PagefileSizeMB" -Type MultiString
    Write-Host "Pagefile size updated. A reboot is required for this to take effect." -ForegroundColor Yellow
}

Write-Host "Tuning SMB server for multiple concurrent clients..."
Set-SmbServerConfiguration -EnableMultiChannel $true `
    -Smb2CreditsMin $SmbCreditsMin -Smb2CreditsMax $SmbCreditsMax -Confirm:$false

Write-Host "Increasing event log sizes..."
wevtutil sl Security    "/ms:$($SecurityLogSizeMB * 1MB)"
wevtutil sl System      "/ms:$($SystemLogSizeMB * 1MB)"
wevtutil sl Application "/ms:$($ApplicationLogSizeMB * 1MB)"

Write-Host ""
Write-Host "Hardening applied. Reboot the server to activate the new pagefile size." -ForegroundColor Yellow
