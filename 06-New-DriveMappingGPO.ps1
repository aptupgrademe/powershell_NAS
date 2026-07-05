#Requires -RunAsAdministrator
#Requires -Modules GroupPolicy, ActiveDirectory

<#
.SYNOPSIS
    Creates and links a domain GPO that maps network drives at user logon.

.DESCRIPTION
    Creates a GPO that populates the "Run these programs at user logon" Administrative
    Template policy (HKCU\Software\Microsoft\Windows\CurrentVersion\Policies\Run) with one
    `net use` command per drive mapping. This policy is a core, always-processed part of
    Group Policy (delivered via registry.pol like any other Administrative Template
    setting), so it works reliably without needing the Group Policy Preferences "Drive
    Maps" client-side extension, which has no supported PowerShell cmdlet and would
    otherwise require manually editing SYSVOL/AD internals.

.PARAMETER GPOName
    Name of the GPO to create.

.PARAMETER DriveMappings
    Array of hashtables with Letter / Path keys, one per drive to map.

.PARAMETER LinkTarget
    Distinguished Name the GPO is linked to. Defaults to the current domain root.

.EXAMPLE
    .\06-New-DriveMappingGPO.ps1

.EXAMPLE
    .\06-New-DriveMappingGPO.ps1 -DriveMappings @(
        @{ Letter = "Z"; Path = "\\192.168.10.50\shared" },
        @{ Letter = "Y"; Path = "\\192.168.10.50\angelika" }
    )

.NOTES
    Applies to User Configuration, so it takes effect at the next user logon (or after
    `gpupdate /force` + logoff/logon). Verify with `gpresult /r` on a client if a mapped
    drive doesn't show up as expected.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter()]
    [string]$GPOName = "Homelab-DriveMappings",

    [Parameter()]
    [hashtable[]]$DriveMappings = @(
        @{ Letter = "Z"; Path = "\\192.168.10.50\shared" },
        @{ Letter = "Y"; Path = "\\192.168.10.50\angelika" }
    ),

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
    New-GPO -Name $GPOName -Comment "Maps homelab network drives at user logon" | Out-Null
}

$runKey = "HKCU\Software\Microsoft\Windows\CurrentVersion\Policies\Run"
$i = 1
foreach ($mapping in $DriveMappings) {
    $letter = $mapping.Letter.TrimEnd(':')
    $path = $mapping.Path
    $command = "cmd.exe /c `"net use ${letter}: $path /persistent:yes`""

    Write-Host "Mapping ${letter}: -> $path"
    Set-GPRegistryValue -Name $GPOName -Key $runKey -ValueName "$i" -Type String -Value $command | Out-Null
    $i++
}

if ($PSCmdlet.ShouldProcess($LinkTarget, "Link GPO '$GPOName'")) {
    New-GPLink -Name $GPOName -Target $LinkTarget -LinkEnabled Yes | Out-Null
}

Write-Host "GPO '$GPOName' created and linked to '$LinkTarget'."
Write-Host "Drive mappings take effect at the next user logon (or 'gpupdate /force' + re-logon)." -ForegroundColor Yellow
