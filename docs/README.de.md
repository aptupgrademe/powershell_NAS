# Windows Server 2025 Homelab — Einrichtungsskripte

*[English](../README.md) | Deutsch | [Français](README.fr.md)*

Dieses Repository enthält PowerShell-Skripte, die die Konfiguration eines Windows Server
2025 Homelab-NAS/Servers reproduzieren.

**Host:** `win25k1` — HP MicroServer Gen10 Plus V2, 31 GB RAM
**Domäne:** `muench.home.arpa` (NetBIOS: `MUENCH`)
**IP:** `192.168.10.50`
**Datum der ursprünglichen Einrichtung:** 2026-07-01

Alle Skripte sind so geschrieben, dass sie einzeln und in beliebiger Reihenfolge
ausgeführt werden können, sofern nicht anders vermerkt. Jedes Skript verfügt über
kommentarbasierte Hilfe — `Get-Help .\<skript>.ps1 -Full` liefert die vollständige
Parameter-Dokumentation.

## Voraussetzungen

- Windows Server 2025, PowerShell 5.1+, ausgeführt **als Administrator**.
- Die Skripte `03`, `04` und `06` benötigen die RSAT-Module `ActiveDirectory` und
  `GroupPolicy` und müssen auf einem (oder mit Verbindung zu einem) Domain Controller
  für `muench.home.arpa` ausgeführt werden.
- Ansonsten keine externen Abhängigkeiten oder Internetzugang erforderlich.

## Umgang mit Passwörtern & Secrets

**Kein Skript in diesem Repository enthält ein echtes Passwort, einen Schlüssel oder ein
anderes Secret — nur Parameter/Platzhalter, die zur Laufzeit befüllt werden.** Das ist
wichtig, weil dieses Repository versioniert ist: Alles, was einmal in die Git-Historie
committet wurde, bleibt dauerhaft wiederherstellbar — auch wenn ein späterer Commit es
scheinbar "entfernt", und erst recht, sobald es auf ein Remote wie GitHub gepusht wurde.

Konkret für [`03-New-ADHomeUsers.ps1`](../03-New-ADHomeUsers.ps1):

- Der Parameter `-Password` ist als `[System.Security.SecureString]` typisiert und
  **verpflichtend, ohne Default-Wert** — das Skript läuft erst, wenn ein Passwort
  übergeben wird. Es bleibt nichts aus einem früheren Testlauf versehentlich stehen.
- `SecureString` hält den Wert über die Windows Data Protection API verschlüsselt im
  Prozessspeicher statt als einfachen `System.String` — dadurch taucht er nicht so
  leicht im Klartext in Transkripten, `Get-History` oder einem Speicherabbild auf wie
  eine normale Variable.
- Der Wert wird ausschließlich an `New-ADUser -AccountPassword` weitergereicht, den
  dafür vorgesehenen Standard-Cmdlet-Parameter — das Skript schreibt das Passwort
  niemals auf die Festplatte, in eine Logdatei oder auf die Konsole.

Möglichkeiten, das Passwort zu übergeben, ohne es je in eine Datei zu schreiben, die
committet wird:

```powershell
# Option A — interaktiv eingeben, einmal pro Lauf (am einfachsten, fuers Homelab empfohlen)
$pw = Read-Host -AsSecureString "Initial password for new users"
.\03-New-ADHomeUsers.ps1 -Password $pw

# Option B — verschluesselte Credential-Datei AUSSERHALB des Repos ablegen (z.B. im
# Benutzerprofil), wiederverwendbar auf derselben Maschine/demselben Benutzerkonto.
# Export-Clixml verschluesselt den SecureString mit DPAPI, gebunden an Benutzer + Maschine
# -- die Datei auf der Platte ist nutzlos, wenn sie auf eine andere Maschine kopiert oder
# von einem anderen Konto geoeffnet wird.
Read-Host -AsSecureString "Initial password" |
    Export-Clixml -Path "$env:USERPROFILE\.secrets\adhomeusers-pw.xml"

$pw = (Import-Clixml -Path "$env:USERPROFILE\.secrets\adhomeusers-pw.xml")
.\03-New-ADHomeUsers.ps1 -Password $pw

# Option C — nicht-interaktiver Automatisierungskontext (z.B. CI-Runner oder geplanter
# Task), der das Passwort zur Laufzeit ueber eine Umgebungsvariable einspeist. Die
# Variable selbst sollte aus einem Secret-Store stammen (z.B. einem CI-Secrets-Vault),
# niemals aus einer Datei in diesem Repo.
$pw = ConvertTo-SecureString $env:AD_NEW_USER_PASSWORD -AsPlainText -Force
.\03-New-ADHomeUsers.ps1 -Password $pw
```

Falls du ein neues Skript hinzufügst, das ein Secret benötigt, folge demselben Muster:
ein verpflichtender Parameter ohne Default, typisiert als `SecureString` (oder
`PSCredential`) — niemals ein Klartext-String-Literal im Skriptkörper. Dasselbe Prinzip
gilt für [`02-Install-OpenSSHServer.ps1`](../02-Install-OpenSSHServer.ps1): Es wird
ausschließlich der Pfad zu einem *öffentlichen* Schlüssel übergeben (`-PublicKeyPath`);
private Schlüssel werden von keinem Skript in diesem Repo referenziert oder kopiert.

## Skripte

| # | Skript | Zweck |
|---|---|---|
| 1 | [`01-New-StoragePoolReFS.ps1`](../01-New-StoragePoolReFS.ps1) | Bündelt 3× Datenplatten zu einem Storage Space mit Parity (RAID5-Äquivalent) und formatiert ihn mit ReFS. |
| 2 | [`02-Install-OpenSSHServer.ps1`](../02-Install-OpenSSHServer.ps1) | Installiert und konfiguriert den OpenSSH-Server für Remote-/Ansible-Verwaltung. |
| 3 | [`03-New-ADHomeUsers.ps1`](../03-New-ADHomeUsers.ps1) | Legt Active-Directory-Benutzerkonten mit `PasswordNeverExpires` an. |
| 4 | [`04-New-WindowsUpdateGPO.ps1`](../04-New-WindowsUpdateGPO.ps1) | Erstellt und verknüpft eine Domain-GPO, die Windows-Update-Installationen ohne WSUS steuert. |
| 5 | [`05-Set-ServerHardeningHomelab.ps1`](../05-Set-ServerHardeningHomelab.ps1) | Wendet Power-, Sicherheits- und Performance-Härtung an (Spooler, LLMNR, NetBIOS, Pagefile, SMB, Eventlogs). |
| 6 | [`06-New-DriveMappingGPO.ps1`](../06-New-DriveMappingGPO.ps1) | Erstellt und verknüpft eine Domain-GPO, die Netzlaufwerke (Z:, Y:) beim Benutzer-Logon verbindet. |

### 1. Storage Pool + ReFS

Fasst 3× WD Red SA500 2-TB-Platten zu einem Storage Pool mit **Parity**-Resilienz
zusammen und formatiert das resultierende ~3,6-TB-Volume mit **ReFS** (Prüfsummen +
Selbstheilung).

```powershell
.\01-New-StoragePoolReFS.ps1 -DiskFriendlyNamePattern "WD Red SA500*" -DriveLetter D
```

**Bekannte Einschränkung:** VSS-Schattenkopien funktionieren **nicht** auf ReFS.
Stattdessen Windows Server Backup oder `Checkpoint-Volume` verwenden.

### 2. OpenSSH Server

Installiert die `OpenSSH.Server`-Capability, stellt `sshd` auf automatischen Start,
macht PowerShell zur Standard-Shell für SSH-Sitzungen und erweitert die
Firewall-Regel auf alle Netzwerkprofile (die eingebaute Regel deckt nur "Private" ab,
was nicht ausreicht, sobald der Host domänen-eingebunden ist).

```powershell
.\02-Install-OpenSSHServer.ps1 -PublicKeyPath "C:\keys\admin_id_ed25519.pub"
```

Administrator-Schlüssel werden in `C:\ProgramData\ssh\administrators_authorized_keys`
geschrieben, mit ACLs, die ausschließlich auf `SYSTEM` und `BUILTIN\Administrators`
beschränkt sind (diese Datei darf nicht gruppen- oder benutzerbeschreibbar sein, sonst
weist `sshd` sie zurück).

### 3. Active Directory Domänenbenutzer

Legt die Homelab-Familien-/Benutzerkonten in `muench.home.arpa` an, alle mit
`PasswordNeverExpires = $true`. Das Passwort wird ausschließlich im Speicher als
`SecureString` übergeben — es ist niemals im Skript hinterlegt. Siehe
[Umgang mit Passwörtern & Secrets](#umgang-mit-passwörtern--secrets) oben für die
vollständige Begründung und alternative Übergabewege.

```powershell
$pw = Read-Host -AsSecureString "Initial password for new users"
.\03-New-ADHomeUsers.ps1 -Password $pw
```

### 4. Windows-Update-GPO (ohne WSUS)

Erstellt und verknüpft die GPO `Windows11-UpdatePolicy` mit der Domänen-Root:

- Installiert Updates täglich um 19:00 Uhr, erzwingt keinen Neustart bei angemeldeten Benutzern.
- Verzögert Qualitäts-/Sicherheitsupdates um 7 Tage, Feature-Updates um 60 Tage.
- Beschränkt Neustarts auf die Zeit außerhalb der aktiven Stunden (07:00–20:00 Uhr).

```powershell
.\04-New-WindowsUpdateGPO.ps1
```

### 5. Server-Härtung & Performance

```powershell
.\05-Set-ServerHardeningHomelab.ps1
```

Wendet der Reihe nach an:

1. **Power Plan** — Ausbalanciert, Platten schalten nie ab, Display sofort aus (Headless-Betrieb).
2. **Print Spooler** — gestoppt und deaktiviert (PrintNightmare und Nachfolge-CVEs).
3. **LLMNR** — deaktiviert, um Namensauflösungs-MITM-/Relay-Angriffe im LAN zu verhindern.
4. **NetBIOS über TCP/IP** — auf allen Adaptern deaktiviert.
5. **Pagefile** — fest auf 8 GB statt automatisch verwaltet (~1,5× RAM wären 46 GB auf
   diesem 31-GB-System). **Erfordert einen Neustart, um wirksam zu werden.**
6. **SMB-Server** — Multichannel aktiviert, Credit-Fenster erweitert (128–2048) für
   mehrere gleichzeitige Clients.
7. **Eventlog-Größen** — erhöht (Security: 100 MB, System/Application: 50 MB); die
   Standardgröße von 20 MB reicht nicht für eine sinnvolle Aufbewahrung.

### 6. Laufwerksverbindungs-GPO (Z:, Y:)

Erstellt und verknüpft die GPO `Homelab-DriveMappings`, die Netzlaufwerke beim
Benutzer-Logon über die Administrative-Vorlage "Diese Programme beim Anmelden des
Benutzers ausführen" verbindet
(`HKCU\Software\Microsoft\Windows\CurrentVersion\Policies\Run`). Dafür wird
ausschließlich `Set-GPRegistryValue` verwendet, derselbe unterstützte Mechanismus wie in
Skript `04` — anders als bei den Group Policy Preferences "Laufwerkzuordnungen" ist
dafür kein nicht unterstütztes Bearbeiten von SYSVOL/XML-Dateien nötig.

```powershell
.\06-New-DriveMappingGPO.ps1
```

Standard-Zuordnungen:

| Laufwerk | Ziel |
|---|---|
| `Z:` | `\\192.168.10.50\shared` |
| `Y:` | `\\192.168.10.50\angelika` |

Wird beim nächsten Benutzer-Logon wirksam, oder sofort nach `gpupdate /force` gefolgt
von Abmelden/Anmelden. Mit `gpresult /r` auf einem Client prüfen, ob die GPO angewendet
wurde.

## Benchmark-Ergebnisse (Storage Pool, Laufwerk `D:`)

Gemessen mit `diskspd` (Microsoft), direktes I/O, ohne OS-Cache:

| Test | Ergebnis |
|---|---|
| Sequentielles Schreiben (1-MB-Blöcke) | ~89 MB/s |
| 4K Random Write | ~1.318 IOPS |
| Sequentielles Lesen | > GbE-Limit (625 MB/s max. über das Netzwerk) |

Sequentielle Schreibrate ist bei einem Storage-Spaces-Parity-Volume typischerweise
niedriger als bei einer einzelnen SSD, wegen des Read-Modify-Write-Zyklus für die
Paritätsberechnung. Für ein Heimnetz-NAS über Gigabit-Ethernet (theoretisches Limit
125 MB/s) ist 89 MB/s mehr als ausreichend.

## Bekannte Einschränkungen

| Thema | Einschränkung |
|---|---|
| VSS-Schattenkopien | Nicht kompatibel mit ReFS — stattdessen Windows Server Backup verwenden. |
| Pagefile-Änderung | Wird erst nach einem Neustart wirksam. |
| SMB von Linux-Clients | Explizit mit `vers=3.1.1,rsize=16777216,wsize=16777216` mounten. |
