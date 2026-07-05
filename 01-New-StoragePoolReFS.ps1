#Requires -RunAsAdministrator
#Requires -Modules Storage

<#
.SYNOPSIS
    Creates a parity Storage Pool from a set of physical disks and formats it with ReFS.

.DESCRIPTION
    Groups the matching physical disks into a Storage Pool, creates a virtual disk with
    Parity resiliency (RAID5-equivalent), initializes it as GPT, creates a single partition
    using the maximum size, and formats it with ReFS.

    ReFS provides checksums and self-healing but does NOT support VSS shadow copies.
    Use Windows Server Backup or Checkpoint-Volume for backups on this volume instead.

.PARAMETER DiskFriendlyNamePattern
    Wildcard pattern used to select the physical disks that go into the pool.

.PARAMETER PoolName
    Friendly name of the new Storage Pool.

.PARAMETER VirtualDiskName
    Friendly name of the new virtual disk inside the pool.

.PARAMETER DriveLetter
    Drive letter assigned to the new volume.

.PARAMETER ResiliencySettingName
    Storage Spaces resiliency setting (e.g. Parity, Mirror, Simple).

.PARAMETER FileSystemLabel
    Volume label applied when formatting.

.EXAMPLE
    .\01-New-StoragePoolReFS.ps1 -DiskFriendlyNamePattern "WD Red SA500*" -DriveLetter D

.NOTES
    A reboot is not required. Re-running this script after the pool already exists will fail
    fast with a clear error instead of silently reusing/duplicating the pool.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter()]
    [string]$DiskFriendlyNamePattern = "WD Red SA500*",

    [Parameter()]
    [string]$PoolName = "DataPool",

    [Parameter()]
    [string]$VirtualDiskName = "DataVol",

    [Parameter()]
    [ValidatePattern('^[A-Za-z]$')]
    [string]$DriveLetter = "D",

    [Parameter()]
    [ValidateSet("Parity", "Mirror", "Simple")]
    [string]$ResiliencySettingName = "Parity",

    [Parameter()]
    [string]$FileSystemLabel = "DataPool"
)

$ErrorActionPreference = "Stop"

if (Get-StoragePool -FriendlyName $PoolName -ErrorAction SilentlyContinue) {
    throw "Storage Pool '$PoolName' already exists. Remove it first or choose a different -PoolName."
}

Write-Host "Selecting physical disks matching '$DiskFriendlyNamePattern'..."
$disks = Get-PhysicalDisk | Where-Object { $_.FriendlyName -like $DiskFriendlyNamePattern -and $_.CanPool }

if (-not $disks) {
    throw "No poolable physical disks found matching pattern '$DiskFriendlyNamePattern'."
}
Write-Host "Found $($disks.Count) disk(s): $($disks.FriendlyName -join ', ')"

$subsystem = Get-StorageSubSystem

if ($PSCmdlet.ShouldProcess($PoolName, "Create Storage Pool")) {
    New-StoragePool `
        -FriendlyName $PoolName `
        -StorageSubSystemUniqueId $subsystem.UniqueId `
        -PhysicalDisks $disks | Out-Null
    Write-Host "Storage Pool '$PoolName' created."
}

if ($PSCmdlet.ShouldProcess($VirtualDiskName, "Create virtual disk ($ResiliencySettingName)")) {
    New-VirtualDisk `
        -StoragePoolFriendlyName $PoolName `
        -FriendlyName $VirtualDiskName `
        -ResiliencySettingName $ResiliencySettingName `
        -UseMaximumSize | Out-Null
    Write-Host "Virtual disk '$VirtualDiskName' created with $ResiliencySettingName resiliency."
}

$virtualDisk = Get-VirtualDisk -FriendlyName $VirtualDiskName
$disk = $virtualDisk | Get-Disk

if ($PSCmdlet.ShouldProcess($VirtualDiskName, "Initialize disk, partition and format as ReFS")) {
    if ($disk.PartitionStyle -eq "RAW") {
        Initialize-Disk -InputObject $disk -PartitionStyle GPT -PassThru | Out-Null
    }

    New-Partition -DiskNumber $disk.Number -UseMaximumSize -DriveLetter $DriveLetter | Out-Null
    Format-Volume -DriveLetter $DriveLetter -FileSystem ReFS -NewFileSystemLabel $FileSystemLabel -Confirm:$false | Out-Null

    Write-Host "Volume $($DriveLetter): formatted with ReFS (label: '$FileSystemLabel')."
}

Write-Host ""
Write-Host "IMPORTANT: VSS shadow copies are not supported on ReFS. Use Windows Server Backup" -ForegroundColor Yellow
Write-Host "or Checkpoint-Volume for backing up this volume." -ForegroundColor Yellow
