# Windows Server 2025 Homelab — Scripts de configuration

*[English](../README.md) | [Deutsch](README.de.md) | Français*

Ce dépôt contient des scripts PowerShell qui reproduisent la configuration d'un
serveur/NAS Windows Server 2025 en homelab.

**Hôte :** `win25k1` — HP MicroServer Gen10 Plus V2, 31 Go de RAM
**Domaine :** `muench.home.arpa` (NetBIOS : `MUENCH`)
**IP :** `192.168.10.50`
**Date de la configuration initiale :** 2026-07-01

Tous les scripts sont conçus pour être exécutés individuellement et dans n'importe
quel ordre, sauf indication contraire. Chaque script dispose d'une aide basée sur des
commentaires — exécutez `Get-Help .\<script>.ps1 -Full` pour la documentation complète
des paramètres.

## Prérequis

- Windows Server 2025, PowerShell 5.1+, exécuté **en tant qu'administrateur**.
- Les scripts `03`, `04` et `06` nécessitent les modules RSAT `ActiveDirectory` et
  `GroupPolicy`, et doivent être exécutés sur (ou avec une connexion vers) un contrôleur
  de domaine pour `muench.home.arpa`.
- Aucune autre dépendance externe ni accès Internet requis.

## Gestion des mots de passe et secrets

**Aucun script de ce dépôt ne contient de mot de passe, clé ou autre secret réel — 
uniquement des paramètres/emplacements réservés que vous renseignez à l'exécution.**
C'est important car ce dépôt est versionné : tout ce qui a été committé dans
l'historique Git reste récupérable indéfiniment, même après qu'un commit ultérieur
l'ait apparemment « supprimé », et encore plus une fois poussé vers un dépôt distant
comme GitHub.

Concrètement, pour [`03-New-ADHomeUsers.ps1`](../03-New-ADHomeUsers.ps1) :

- Le paramètre `-Password` est typé `[System.Security.SecureString]` et **obligatoire,
  sans valeur par défaut** — le script ne s'exécute pas tant qu'une valeur n'est pas
  fournie, et rien ne peut subsister accidentellement d'un test précédent.
- `SecureString` conserve la valeur chiffrée en mémoire de processus via l'API Windows
  Data Protection, plutôt que sous forme de `System.String` en clair — elle n'apparaît
  donc pas aussi facilement en clair dans les transcriptions, `Get-History` ou un vidage
  mémoire qu'une variable normale.
- La valeur n'est transmise qu'à `New-ADUser -AccountPassword`, le paramètre de cmdlet
  standard prévu à cet effet — le script n'écrit jamais le mot de passe sur le disque,
  dans un fichier journal, ni sur la console.

Façons de fournir le mot de passe sans jamais le saisir dans un fichier committé :

```powershell
# Option A - saisie interactive, une fois par execution (le plus simple, recommande pour un homelab)
$pw = Read-Host -AsSecureString "Initial password for new users"
.\03-New-ADHomeUsers.ps1 -Password $pw

# Option B - stocker un fichier d'identifiants chiffre EN DEHORS du depot (par ex. dans
# le profil utilisateur), reutilisable sur la meme machine/le meme compte. Export-Clixml
# chiffre le SecureString avec DPAPI, lie a l'utilisateur + la machine -- le fichier sur
# le disque est inutilisable s'il est copie sur une autre machine ou ouvert par un autre compte.
Read-Host -AsSecureString "Initial password" |
    Export-Clixml -Path "$env:USERPROFILE\.secrets\adhomeusers-pw.xml"

$pw = (Import-Clixml -Path "$env:USERPROFILE\.secrets\adhomeusers-pw.xml")
.\03-New-ADHomeUsers.ps1 -Password $pw

# Option C - contexte d'automatisation non interactif (ex. runner CI ou tache planifiee)
# qui injecte le mot de passe via une variable d'environnement a l'execution. Cette
# variable doit elle-meme provenir d'un coffre-fort de secrets (ex. secrets CI), jamais
# d'un fichier de ce depot.
$pw = ConvertTo-SecureString $env:AD_NEW_USER_PASSWORD -AsPlainText -Force
.\03-New-ADHomeUsers.ps1 -Password $pw
```

Si vous ajoutez un nouveau script nécessitant un secret, suivez le même modèle : un
paramètre obligatoire sans valeur par défaut, typé `SecureString` (ou `PSCredential`) —
jamais une chaîne littérale en clair dans le corps du script. Le même principe
s'applique à [`02-Install-OpenSSHServer.ps1`](../02-Install-OpenSSHServer.ps1) : seul le
chemin vers une clé *publique* est transmis (`-PublicKeyPath`) ; les clés privées ne
sont jamais référencées ni copiées par aucun script de ce dépôt.

## Scripts

| # | Script | Objectif |
|---|---|---|
| 1 | [`01-New-StoragePoolReFS.ps1`](../01-New-StoragePoolReFS.ps1) | Regroupe 3 disques de données dans un Storage Space avec parité (équivalent RAID5) et le formate en ReFS. |
| 2 | [`02-Install-OpenSSHServer.ps1`](../02-Install-OpenSSHServer.ps1) | Installe et configure le serveur OpenSSH pour l'administration à distance/via Ansible. |
| 3 | [`03-New-ADHomeUsers.ps1`](../03-New-ADHomeUsers.ps1) | Crée des comptes utilisateurs Active Directory avec `PasswordNeverExpires`. |
| 4 | [`04-New-WindowsUpdateGPO.ps1`](../04-New-WindowsUpdateGPO.ps1) | Crée et lie une GPO de domaine qui planifie les installations Windows Update sans WSUS. |
| 5 | [`05-Set-ServerHardeningHomelab.ps1`](../05-Set-ServerHardeningHomelab.ps1) | Applique un durcissement d'alimentation, de sécurité et de performance (Spooler, LLMNR, NetBIOS, fichier d'échange, SMB, journaux d'événements). |
| 6 | [`06-New-DriveMappingGPO.ps1`](../06-New-DriveMappingGPO.ps1) | Crée et lie une GPO de domaine qui mappe des lecteurs réseau (Z:, Y:) à la connexion de l'utilisateur. |

### 1. Storage Pool + ReFS

Combine 3 disques WD Red SA500 de 2 To dans un Storage Pool avec résilience **Parity**
et formate le volume résultant (~3,6 To) en **ReFS** (sommes de contrôle +
auto-réparation).

```powershell
.\01-New-StoragePoolReFS.ps1 -DiskFriendlyNamePattern "WD Red SA500*" -DriveLetter D
```

**Limitation connue :** les clichés instantanés VSS ne fonctionnent **pas** sur ReFS.
Utilisez Windows Server Backup ou `Checkpoint-Volume` à la place.

### 2. Serveur OpenSSH

Installe la fonctionnalité `OpenSSH.Server`, configure `sshd` en démarrage
automatique, fait de PowerShell le shell par défaut des sessions SSH, et élargit la
règle de pare-feu à tous les profils réseau (la règle intégrée ne couvre que
« Private », ce qui est insuffisant une fois l'hôte joint au domaine).

```powershell
.\02-Install-OpenSSHServer.ps1 -PublicKeyPath "C:\keys\admin_id_ed25519.pub"
```

Les clés des administrateurs sont écrites dans
`C:\ProgramData\ssh\administrators_authorized_keys`, avec des ACL restreintes
uniquement à `SYSTEM` et `BUILTIN\Administrators` (ce fichier ne doit être modifiable
ni par un groupe ni par un utilisateur, sinon `sshd` le rejette).

### 3. Utilisateurs de domaine Active Directory

Crée les comptes utilisateurs familiaux du homelab dans `muench.home.arpa`, tous avec
`PasswordNeverExpires = $true`. Le mot de passe n'est transmis qu'en mémoire sous forme
de `SecureString` — il n'est jamais codé en dur dans le script. Voir
[Gestion des mots de passe et secrets](#gestion-des-mots-de-passe-et-secrets)
ci-dessus pour la justification complète et d'autres méthodes de saisie.

```powershell
$pw = Read-Host -AsSecureString "Initial password for new users"
.\03-New-ADHomeUsers.ps1 -Password $pw
```

### 4. GPO Windows Update (sans WSUS)

Crée et lie la GPO `Windows11-UpdatePolicy` à la racine du domaine :

- Installe les mises à jour quotidiennement à 19h00, sans forcer de redémarrage tant
  que des utilisateurs sont connectés.
- Diffère les mises à jour qualité/sécurité de 7 jours, les mises à jour de
  fonctionnalités de 60 jours.
- Limite les redémarrages en dehors des heures actives (07h00–20h00).

```powershell
.\04-New-WindowsUpdateGPO.ps1
```

### 5. Durcissement du serveur & performance

```powershell
.\05-Set-ServerHardeningHomelab.ps1
```

Applique, dans l'ordre :

1. **Plan d'alimentation** — Équilibré, les disques ne se mettent jamais en veille,
   écran éteint immédiatement (serveur sans écran).
2. **Spouleur d'impression** — arrêté et désactivé (PrintNightmare et CVE
   successeurs).
3. **LLMNR** — désactivé, pour empêcher les attaques MITM/relais de résolution de
   noms sur le LAN.
4. **NetBIOS sur TCP/IP** — désactivé sur tous les adaptateurs.
5. **Fichier d'échange (pagefile)** — fixé à 8 Go au lieu d'une gestion automatique
   (~1,5× la RAM donnerait 46 Go sur ce système de 31 Go). **Nécessite un redémarrage
   pour prendre effet.**
6. **Serveur SMB** — multicanal activé, fenêtre de crédits élargie (128–2048) pour
   plusieurs clients simultanés.
7. **Taille des journaux d'événements** — augmentée (Sécurité : 100 Mo,
   Système/Application : 50 Mo) ; la taille par défaut de 20 Mo se remplit trop vite
   pour une rétention utile.

### 6. GPO de mappage de lecteurs (Z:, Y:)

Crée et lie la GPO `Homelab-DriveMappings`, qui mappe des lecteurs réseau à la connexion
de l'utilisateur via le modèle d'administration « Exécuter ces programmes lors de la
connexion de l'utilisateur »
(`HKCU\Software\Microsoft\Windows\CurrentVersion\Policies\Run`). Cela n'utilise que
`Set-GPRegistryValue`, le même mécanisme pris en charge que dans le script `04` —
contrairement aux préférences de stratégie de groupe « Lecteurs mappés », cela ne
nécessite aucune modification non prise en charge de SYSVOL/XML.

```powershell
.\06-New-DriveMappingGPO.ps1
```

Mappages par défaut :

| Lecteur | Cible |
|---|---|
| `Z:` | `\\192.168.10.50\shared` |
| `Y:` | `\\192.168.10.50\angelika` |

Prend effet à la prochaine connexion de l'utilisateur, ou immédiatement après
`gpupdate /force` suivi d'une déconnexion/reconnexion. Utilisez `gpresult /r` sur un
client pour confirmer que la GPO s'est appliquée.

## Résultats de benchmark (Storage Pool, lecteur `D:`)

Mesurés avec `diskspd` (Microsoft), E/S directes, cache OS contourné :

| Test | Résultat |
|---|---|
| Écriture séquentielle (blocs de 1 Mo) | ~89 Mo/s |
| Écriture aléatoire 4K | ~1 318 IOPS |
| Lecture séquentielle | > limite GbE (625 Mo/s max sur le réseau) |

Le débit d'écriture séquentielle est généralement plus faible sur un volume Storage
Spaces en Parity que sur un seul SSD, en raison du cycle de lecture-modification-écriture
nécessaire au calcul de la parité. Pour un NAS domestique sur Gigabit Ethernet (limite
théorique de 125 Mo/s), 89 Mo/s est largement suffisant.

## Limitations connues

| Sujet | Limitation |
|---|---|
| Clichés instantanés VSS | Incompatibles avec ReFS — utiliser Windows Server Backup à la place. |
| Modification du pagefile | Ne prend effet qu'après un redémarrage. |
| SMB depuis des clients Linux | Monter explicitement avec `vers=3.1.1,rsize=16777216,wsize=16777216`. |
