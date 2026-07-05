# Windows Server 2025 Homelab — Setup Scripts

This repository contains PowerShell scripts that reproduce the configuration applied to a
Windows Server 2025 homelab NAS/server.

**Host:** `win25k1` — HP MicroServer Gen10 Plus V2, 31 GB RAM
**Domain:** `muench.home.arpa` (NetBIOS: `MUENCH`)
**IP:** `192.168.10.50`
**Date of original setup:** 2026-07-01

All scripts are written to be run individually and in any order unless noted otherwise.
Each script has comment-based help — run `Get-Help .\<script>.ps1 -Full` for full parameter
documentation.

## Prerequisites

- Windows Server 2025, PowerShell 5.1+ run **as Administrator**.
- Scripts `03`, `04` and `06` require the `ActiveDirectory` and `GroupPolicy` RSAT modules
  and must be run on (or with connectivity to) a Domain Controller for `muench.home.arpa`.
- No external dependencies or internet access required otherwise.

## Secrets & Password Handling

**No script in this repository contains a real password, key, or other secret — only
parameters/placeholders that you fill in at run time.** This matters because this repo is
version-controlled: anything committed to git history stays recoverable indefinitely, even
after a later commit "removes" it, and even more so once pushed to a remote such as GitHub.

Specifically for [`03-New-ADHomeUsers.ps1`](03-New-ADHomeUsers.ps1):

- The `-Password` parameter is typed as `[System.Security.SecureString]` and is
  **mandatory with no default value** — the script will not run until you supply one, and
  there is nothing to accidentally leave in place from a previous test run.
- `SecureString` holds the value encrypted in process memory (via the Windows Data
  Protection API) rather than as a plain `System.String`, so it doesn't show up in plain
  text in transcripts, `Get-History`, or a memory dump as easily as a normal variable would.
- The value is only ever passed on to `New-ADUser -AccountPassword`, which is the standard
  cmdlet parameter for this purpose — the script never writes the password to disk, to a
  log file, or to the console.

Ways to supply the password without ever typing it into a file that gets committed:

```powershell
# Option A — type it interactively, once per run (simplest, recommended for a homelab)
$pw = Read-Host -AsSecureString "Initial password for new users"
.\03-New-ADHomeUsers.ps1 -Password $pw

# Option B — store an encrypted credential file OUTSIDE the repo (e.g. in your profile
# folder), reusable across runs on the same machine/user account. Export-Clixml encrypts
# the SecureString with DPAPI, tied to the current user + machine, so the file on disk is
# useless if copied to another machine or opened by another account.
Read-Host -AsSecureString "Initial password" |
    Export-Clixml -Path "$env:USERPROFILE\.secrets\adhomeusers-pw.xml"

$pw = (Import-Clixml -Path "$env:USERPROFILE\.secrets\adhomeusers-pw.xml")
.\03-New-ADHomeUsers.ps1 -Password $pw

# Option C — non-interactive/automation context (e.g. a CI runner or scheduled task) that
# injects the password via an environment variable at run time. The env var itself should
# come from a secret store (e.g. a CI secrets vault), never from a file in this repo.
$pw = ConvertTo-SecureString $env:AD_NEW_USER_PASSWORD -AsPlainText -Force
.\03-New-ADHomeUsers.ps1 -Password $pw
```

If you ever add a new script that needs a secret, follow the same pattern: a mandatory
parameter with no default, typed as `SecureString` (or a `PSCredential`) — never a plain
string literal in the script body. The same principle applies to
[`02-Install-OpenSSHServer.ps1`](02-Install-OpenSSHServer.ps1): only the path to a
*public* key is ever passed in (`-PublicKeyPath`); private keys are never referenced by,
or copied through, any script in this repo.

## Scripts

| # | Script | Purpose |
|---|---|---|
| 1 | [`01-New-StoragePoolReFS.ps1`](01-New-StoragePoolReFS.ps1) | Pools 3× data disks into a parity (RAID5-equivalent) Storage Space and formats it as ReFS. |
| 2 | [`02-Install-OpenSSHServer.ps1`](02-Install-OpenSSHServer.ps1) | Installs and configures OpenSSH Server for remote/Ansible administration. |
| 3 | [`03-New-ADHomeUsers.ps1`](03-New-ADHomeUsers.ps1) | Creates Active Directory user accounts with `PasswordNeverExpires`. |
| 4 | [`04-New-WindowsUpdateGPO.ps1`](04-New-WindowsUpdateGPO.ps1) | Creates and links a domain GPO that schedules Windows Update installs without WSUS. |
| 5 | [`05-Set-ServerHardeningHomelab.ps1`](05-Set-ServerHardeningHomelab.ps1) | Applies power, security and performance hardening (Spooler, LLMNR, NetBIOS, pagefile, SMB, event logs). |
| 6 | [`06-New-DriveMappingGPO.ps1`](06-New-DriveMappingGPO.ps1) | Creates and links a domain GPO that maps network drives (Z:, Y:) at user logon. |

### 1. Storage Pool + ReFS

Combines 3× WD Red SA500 2 TB disks into a Storage Pool with **Parity** resiliency and
formats the resulting ~3.6 TB volume with **ReFS** (checksums + self-healing).

```powershell
.\01-New-StoragePoolReFS.ps1 -DiskFriendlyNamePattern "WD Red SA500*" -DriveLetter D
```

**Known limitation:** VSS shadow copies do **not** work on ReFS. Use Windows Server Backup
or `Checkpoint-Volume` instead.

### 2. OpenSSH Server

Installs the `OpenSSH.Server` capability, sets `sshd` to start automatically, makes
PowerShell the default shell for SSH sessions, and widens the firewall rule to all
network profiles (the built-in rule only covers "Private", which is not enough once the
host is domain-joined).

```powershell
.\02-Install-OpenSSHServer.ps1 -PublicKeyPath "C:\keys\admin_id_ed25519.pub"
```

Administrator keys are written to `C:\ProgramData\ssh\administrators_authorized_keys`
with ACLs restricted to `SYSTEM` and `BUILTIN\Administrators` only (this file must not be
group- or user-writable, or `sshd` will reject it).

### 3. Active Directory Domain Users

Creates the homelab family/user accounts in `muench.home.arpa`, all with
`PasswordNeverExpires = $true`. The password is only ever passed in-memory as a
`SecureString` — it is never hardcoded in the script. See
[Secrets & Password Handling](#secrets--password-handling) above for the full rationale
and alternative ways to supply it.

```powershell
$pw = Read-Host -AsSecureString "Initial password for new users"
.\03-New-ADHomeUsers.ps1 -Password $pw
```

### 4. Windows Update GPO (no WSUS)

Creates and links the `Windows11-UpdatePolicy` GPO to the domain root:

- Installs updates daily at 19:00, never force-reboots while users are logged on.
- Defers quality/security updates by 7 days, feature updates by 60 days.
- Restricts reboots to outside of active hours (07:00–20:00).

```powershell
.\04-New-WindowsUpdateGPO.ps1
```

### 5. Server Hardening & Performance

```powershell
.\05-Set-ServerHardeningHomelab.ps1
```

Applies, in order:

1. **Power plan** — Balanced, disks never spin down, display off immediately (headless box).
2. **Print Spooler** — stopped and disabled (PrintNightmare and successor CVEs).
3. **LLMNR** — disabled, to prevent name-resolution MITM/relay attacks on the LAN.
4. **NetBIOS over TCP/IP** — disabled on all adapters.
5. **Pagefile** — fixed at 8 GB instead of auto-managed (~1.5× RAM would be 46 GB on this
   31 GB system). **Requires a reboot to take effect.**
6. **SMB server** — multichannel enabled, credit window widened (128–2048) for multiple
   concurrent clients.
7. **Event log sizes** — increased (Security: 100 MB, System/Application: 50 MB); the
   20 MB default fills up too fast for meaningful retention.

### 6. Drive Mapping GPO (Z:, Y:)

Creates and links the `Homelab-DriveMappings` GPO, which maps network drives at user
logon via the "Run these programs at user logon" Administrative Template policy
(`HKCU\Software\Microsoft\Windows\CurrentVersion\Policies\Run`). This uses only
`Set-GPRegistryValue`, the same supported mechanism as script `04` — unlike Group
Policy Preferences "Drive Maps", it needs no unsupported SYSVOL/XML editing.

```powershell
.\06-New-DriveMappingGPO.ps1
```

Default mappings:

| Drive | Target |
|---|---|
| `Z:` | `\\192.168.10.50\shared` |
| `Y:` | `\\192.168.10.50\angelika` |

Takes effect at the next user logon, or immediately after `gpupdate /force` followed by
a logoff/logon. Use `gpresult /r` on a client to confirm the GPO applied.

## Benchmark Results (Storage Pool, drive `D:`)

Measured with `diskspd` (Microsoft), direct I/O, OS cache bypassed:

| Test | Result |
|---|---|
| Sequential write (1 MB blocks) | ~89 MB/s |
| 4K random write | ~1,318 IOPS |
| Sequential read | > GbE link limit (625 MB/s max over the network) |

Sequential write throughput on a Storage Spaces Parity volume is typically lower than a
single SSD due to the read-modify-write cycle needed for parity calculation. For a home
NAS over Gigabit Ethernet (125 MB/s theoretical limit), 89 MB/s is more than sufficient.

## Known Limitations

| Topic | Limitation |
|---|---|
| VSS shadow copies | Not compatible with ReFS — use Windows Server Backup instead. |
| Pagefile change | Only takes effect after a reboot. |
| SMB from Linux clients | Mount explicitly with `vers=3.1.1,rsize=16777216,wsize=16777216`. |
