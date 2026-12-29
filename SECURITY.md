# Security

FyzAudit reads Active Directory and can change group membership, so its security matters. This page says how to report a problem, what the tool can and cannot do, and how to check your download.

## Report a problem

Please report it privately with [Report a vulnerability](https://github.com/Fyzur/fyzaudit/security/advisories/new), or through the contact form at [fyzurrahman.com](https://fyzurrahman.com/). Do not open a public issue.

Say which version you use, what you did, and what an attacker could do with it. Test only on systems you own or have permission to test. One person maintains this tool, so there is no fixed answer time, but security reports come first. You will be credited in the fix if you want to be.

## Supported versions

Only the newest release gets security fixes.

## What it does to keep you safe

| Topic | How it works |
| --- | --- |
| Rights | It runs as you. It has no service, no agent and no rights of its own. |
| Passwords | It never reads, asks for or stores a password. Attributes that hold secrets are refused. |
| Network | It talks only to your domain controllers. It has no telemetry, no update check and sends nothing to the internet. |
| Window | The window is a page on your own computer (`localhost`), on a random port, protected by a random key. Other computers cannot reach it. |
| Changes | Only `src/Private/Changes.ps1` writes to AD. Every change is shown first and needs a reason and a confirmation. |
| Limits | It never creates or deletes accounts or groups. It never changes your own account, and it warns before giving admin rights. At most 100 changes at a time. |
| Read-only | `-ReadOnly` turns every change off. |
| Names from AD | They are shown as text, never as code, and are escaped in every query. |

Automated tests check these rules on every change to the code.

## What to be careful with

- **Reports hold real people.** Keep the audits folder as safe as the systems it describes.
- **It can only be as limited as your account.** Use `-ReadOnly`, or an account with read rights only, for people who should just audit.
- **The history file shows edits and gaps, but it is not tamper-proof.** Someone who can rewrite the whole file could rebuild it. Copy it somewhere safe if you rely on it as evidence.
- **The scripts are not signed with a certificate yet.** Check your download as shown below.

## Check your download

Download only from the [releases page](https://github.com/Fyzur/fyzaudit/releases). Each release has a `SHA256SUMS.txt` file.

```powershell
Get-FileHash .\FyzAudit.zip -Algorithm SHA256
```

The result must match the file. With the GitHub CLI you can also check that the ZIP was built from this repository:

```powershell
gh attestation verify .\FyzAudit.zip -R Fyzur/fyzaudit
```
