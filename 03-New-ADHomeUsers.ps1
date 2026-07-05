#Requires -RunAsAdministrator
#Requires -Modules ActiveDirectory

<#
.SYNOPSIS
    Creates a set of Active Directory user accounts with PasswordNeverExpires enabled.

.DESCRIPTION
    Creates one AD user per entry in -Users, using the current domain's DNS root as the
    UPN suffix. Intended for a small homelab domain where password expiry/rotation is not
    managed centrally.

.PARAMETER Users
    Array of hashtables with Sam / First / Last keys, one per account to create.

.PARAMETER Password
    Initial password applied to every created account, as a SecureString. Mandatory, no
    default value — there is no placeholder password anywhere in this script. Supply it
    at run time, e.g. via Read-Host -AsSecureString. See README.md ("Secrets & Password
    Handling") for supported ways to provide this without committing a secret to git.

.PARAMETER ChangePasswordAtLogon
    Whether users must change their password on first logon. Defaults to $false to match
    the original homelab setup; consider setting this to $true outside of a homelab context.

.EXAMPLE
    $pw = Read-Host -AsSecureString "Initial password for new users"
    .\03-New-ADHomeUsers.ps1 -Password $pw

.EXAMPLE
    $pw = Read-Host -AsSecureString "Initial password"
    $users = @(
        @{ Sam = "jdoe"; First = "Jane"; Last = "Doe" }
    )
    .\03-New-ADHomeUsers.ps1 -Users $users -Password $pw
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter()]
    [hashtable[]]$Users = @(
        @{ Sam = "raphael";  First = "Raphael";  Last = "Muench" },
        @{ Sam = "angelika"; First = "Angelika"; Last = "Muench" },
        @{ Sam = "emilia";   First = "Emilia";   Last = "Muench" },
        @{ Sam = "marlon";   First = "Marlon";   Last = "Muench" },
        @{ Sam = "kerstin";  First = "Kerstin";  Last = "Muench" }
    ),

    [Parameter(Mandatory = $true)]
    [System.Security.SecureString]$Password,

    [Parameter()]
    [bool]$ChangePasswordAtLogon = $false
)

$ErrorActionPreference = "Stop"

$domain = (Get-ADDomain).DNSRoot
Write-Host "Creating $($Users.Count) user(s) in domain '$domain'..."

foreach ($u in $Users) {
    $sam = $u.Sam
    $upn = "$sam@$domain"

    if (Get-ADUser -Filter "SamAccountName -eq '$sam'" -ErrorAction SilentlyContinue) {
        Write-Host "Skipping '$sam': account already exists." -ForegroundColor Yellow
        continue
    }

    if ($PSCmdlet.ShouldProcess($sam, "Create AD user")) {
        New-ADUser `
            -Name                  "$($u.First) $($u.Last)" `
            -SamAccountName        $sam `
            -GivenName             $u.First `
            -Surname               $u.Last `
            -UserPrincipalName     $upn `
            -AccountPassword       $Password `
            -Enabled               $true `
            -PasswordNeverExpires  $true `
            -ChangePasswordAtLogon $ChangePasswordAtLogon

        Write-Host "Created '$sam' ($upn)."
    }
}

Write-Host "Done."
