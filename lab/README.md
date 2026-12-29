# FyzAudit lab kit

Builds a small Active Directory with realistic people and planted security flaws, so every part of FyzAudit can be tested. **Only for empty lab machines.** It makes a domain unsafe on purpose and changes the clock.

| Script | Run it on | What it does |
| --- | --- | --- |
| `azure-lab.sh` | Azure Cloud Shell | Makes, stops, starts and deletes the machines |
| `1-Build-Domain.ps1` | DC01, twice | Makes `corp.test`, then plants the flaws. `-Bulk 1800` adds a large group |
| `2-Join-Workstation.ps1` | WS01, twice | Joins the domain and installs the AD tools |
| `3-Check-Lab.ps1` | DC01 | Checks that every flaw is in place, without using FyzAudit |
| `4-Check-FyzAudit.ps1` | WS01 | Runs all ten audits and compares them with the answer key |
| `5-Second-Domain.ps1` | DC02, twice, optional | Makes `emea.corp.test` |

`LabData.ps1` is the single list of people, groups, flaws and expected findings. `Lab.Common.ps1` holds shared code.

## No Azure?

On a Windows PC with an Intel or AMD processor and 16 GB of memory, make two virtual machines (Hyper-V, VMware or VirtualBox) with the Windows Server evaluation from Microsoft, 4 GB each, on a network of their own. Name them DC01 and WS01 and give DC01 a fixed address. Then run the same scripts, with `-DomainController <address of DC01> -AdminName Administrator` on WS01. In VMware or VirtualBox, turn off time sync with the host first.

Macs with Apple chips cannot run normal Windows Server at a useful speed, so use Azure there.

## Why the clock moves

AD writes the dates an account was made, last signed in and last changed its password by itself, and nobody can edit them. So the script turns the clock back 900 days and moves forward to today, making each account at its own time. It takes about 10 minutes and puts the clock right even if a step fails. If it stops halfway, run it again and it carries on.
