#Requires -RunAsAdministrator
#Requires -Modules GroupPolicy

<#
.SYNOPSIS
    Creates and links a domain GPO that controls Windows Update behavior without WSUS.

.DESCRIPTION
    Creates a GPO that installs updates daily at a fixed time without forcing a reboot
    while users are logged on, defers quality updates by a short period and feature
    updates by a longer period, and restricts reboots to outside of active hours.

.PARAMETER GPOName
    Name of the GPO to create.

.PARAMETER InstallTimeHour
    Hour (0-23) at which daily update installation is scheduled.

.PARAMETER DeferQualityUpdatesDays
    Number of days to defer quality (security) updates.

.PARAMETER DeferFeatureUpdatesDays
    Number of days to defer feature updates.

.PARAMETER ActiveHoursStart
    Start of active hours (0-23); no reboots are forced during active hours.

.PARAMETER ActiveHoursEnd
    End of active hours (0-23).

.PARAMETER LinkTarget
    Distinguished Name the GPO is linked to. Defaults to the current domain root.

.EXAMPLE
    .\04-New-WindowsUpdateGPO.ps1 -GPOName "Windows11-UpdatePolicy"
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter()]
    [string]$GPOName = "Windows11-UpdatePolicy",

    [Parameter()]
    [ValidateRange(0, 23)]
    [int]$InstallTimeHour = 19,

    [Parameter()]
    [int]$DeferQualityUpdatesDays = 7,

    [Parameter()]
    [int]$DeferFeatureUpdatesDays = 60,

    [Parameter()]
    [ValidateRange(0, 23)]
    [int]$ActiveHoursStart = 7,

    [Parameter()]
    [ValidateRange(0, 23)]
    [int]$ActiveHoursEnd = 20,

    [Parameter()]
    [string]$LinkTarget
)

$ErrorActionPreference = "Stop"

if (Get-GPO -Name $GPOName -ErrorAction SilentlyContinue) {
    throw "GPO '$GPOName' already exists. Remove it first or choose a different -GPOName."
}

if (-not $LinkTarget) {
    $LinkTarget = (Get-ADDomain).DistinguishedName
}

if ($PSCmdlet.ShouldProcess($GPOName, "Create GPO")) {
    New-GPO -Name $GPOName -Comment "Windows Update policy for Win11 clients" | Out-Null
}

$regAU = "HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU"
$regWU = "HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate"

# Install updates daily at a fixed hour, no forced reboot while users are logged on
Set-GPRegistryValue -Name $GPOName -Key $regAU -ValueName "AUOptions"                     -Type DWord -Value 4
Set-GPRegistryValue -Name $GPOName -Key $regAU -ValueName "ScheduledInstallDay"           -Type DWord -Value 0
Set-GPRegistryValue -Name $GPOName -Key $regAU -ValueName "ScheduledInstallTime"          -Type DWord -Value $InstallTimeHour
Set-GPRegistryValue -Name $GPOName -Key $regAU -ValueName "NoAutoRebootWithLoggedOnUsers" -Type DWord -Value 1

# Defer quality (security) and feature updates
Set-GPRegistryValue -Name $GPOName -Key $regWU -ValueName "DeferQualityUpdates"             -Type DWord -Value 1
Set-GPRegistryValue -Name $GPOName -Key $regWU -ValueName "DeferQualityUpdatesPeriodInDays" -Type DWord -Value $DeferQualityUpdatesDays
Set-GPRegistryValue -Name $GPOName -Key $regWU -ValueName "DeferFeatureUpdates"              -Type DWord -Value 1
Set-GPRegistryValue -Name $GPOName -Key $regWU -ValueName "DeferFeatureUpdatesPeriodInDays"  -Type DWord -Value $DeferFeatureUpdatesDays

# Active hours: no reboot during normal usage
Set-GPRegistryValue -Name $GPOName -Key $regWU -ValueName "SetActiveHours"   -Type DWord -Value 1
Set-GPRegistryValue -Name $GPOName -Key $regWU -ValueName "ActiveHoursStart" -Type DWord -Value $ActiveHoursStart
Set-GPRegistryValue -Name $GPOName -Key $regWU -ValueName "ActiveHoursEnd"   -Type DWord -Value $ActiveHoursEnd

if ($PSCmdlet.ShouldProcess($LinkTarget, "Link GPO '$GPOName'")) {
    New-GPLink -Name $GPOName -Target $LinkTarget -LinkEnabled Yes | Out-Null
}

Write-Host "GPO '$GPOName' created and linked to '$LinkTarget'."
