<div align="center">

<img src="docs/banner.png" alt="FyzAudit. See who has access. Fix what is risky. Prove it." width="100%">

[![Tests](https://github.com/Fyzur/fyzaudit/actions/workflows/test.yml/badge.svg)](https://github.com/Fyzur/fyzaudit/actions/workflows/test.yml)
[![Release](https://img.shields.io/github/v/release/Fyzur/fyzaudit?color=2b4bc4)](https://github.com/Fyzur/fyzaudit/releases)
[![License](https://img.shields.io/badge/license-Apache_2.0-2b4bc4)](LICENSE)
[![PowerShell](https://img.shields.io/badge/PowerShell-5.1_and_7-2b4bc4)](#start-it)

**FyzAudit audits Active Directory, shows how each person got their access, helps you fix what is risky, and keeps the evidence your auditor asks for.**

[**Download**](https://github.com/Fyzur/fyzaudit/releases/latest) · [**Website**](https://fyzur.github.io/fyzaudit/) · [**Video tour**](https://fyzur.github.io/fyzaudit/#video) · [**Suggest something**](https://github.com/Fyzur/fyzaudit/issues/new/choose)

[![Watch the full tour, 4 minutes and 36 seconds, with a voice and subtitles](docs/video.jpg)](https://fyzur.github.io/fyzaudit/#video)

</div>

*Demo data in the video and every picture. Nobody shown is real.*

## Why use it

| You want to know | FyzAudit |
| --- | --- |
| Who can really get in? | Follows every group inside a group, also across domains, and shows the exact path |
| What is risky? | Puts the most urgent accounts first, and says why and what to do next |
| How do I fix it safely? | Shows each change first, asks for a reason, checks AD afterwards, and can put it back |
| How do I prove it? | Keeps who ran what and when, the exact queries, and a hash of every file |

It is free for people and companies, and all the code is open.

## Start it

You need Windows, PowerShell 5.1 or 7, and Edge or Chrome. For a real domain you also need Microsoft's ActiveDirectory module (RSAT).

1. Download `FyzAudit.zip` from the [newest release](https://github.com/Fyzur/fyzaudit/releases/latest).
2. Right-click it, choose **Properties**, tick **Unblock**, then extract it.
3. Double-click **Start-FyzAudit.cmd**.
4. To try everything with made-up data, open **Domains** and choose **Demo company**. No domain needed.

To use your admin account, use **Run as different user**. On a domain controller, right-click **Start-FyzAudit.cmd** and choose **Run as administrator**. Without that, Windows holds back your admin rights and AD hides some account details. The tool then shows a warning, marks those accounts **Unknown** and the audit **Incomplete**.

![Home: what is due, saved audits and quick starts](docs/home.png)

## Audits

| Audit | Answers |
| --- | --- |
| Service accounts | Who owns them, what do they run, and which have admin rights, old passwords or risky settings? |
| Leavers | Who left, by the list from HR, but still has an active account, was disabled late, or signed in afterwards? |
| Groups | Who can get in through these groups, including nested ones? |
| Users | Which groups is this account in, and which give admin rights? |
| Admin rights | Who has admin rights in the domain? |
| Least privilege | Who has rights outside the admin groups, uses an everyday account as admin, has far more access than teammates, or holds two groups that should not mix? |
| Inactive accounts | Which users and computers does nobody use? |
| Disabled accounts | Who was turned off but is still in groups? |
| Group health | Which groups are empty, or have no owner or description? |
| Domain settings | Are the password rules, lockout, managed local admin passwords (LAPS), krbtgt password and similar settings safe? |

There are also **ready-made checks** for one thing, such as groups with no owner. You can build a **custom audit** from any mix of checks, and **run several at once**.

![New audit: a tile for each audit](docs/new-audit.png)

Each audit saves a folder with a report, an Excel workbook with columns for decisions, CSV files, and a record of who ran it, the exact queries and a hash of every file. The next time it runs, the report also shows what is new, gone, worse or better. A report that looked for only some things says so, and does not count as compliance evidence.

![A service account's details: why it is flagged and what to do](docs/service-accounts.png)

**Run it again:** choose **Save to My audits** and how often it should repeat. **Home** shows what is due. Nothing runs by itself, but a Windows scheduled task can run `.\FyzAudit.ps1 -Saved "Monthly service accounts" -NoOpen`.

## Fix access

Work on **one user or group**, or start from an audit:

- add or remove group members
- disable or enable an account
- correct the job title, department, manager, owner or description

Every change is checked against AD first. Nothing happens until you give a reason and confirm, and **Put back** in History reverses it. If you do not have permission, the tool says so and nothing changes.

![The check step: the change, the reason and your confirmation](docs/check-changes.png)

## Access reviews

1. **Send.** Pick groups or an audit. You get one Excel file for each manager or owner, with only their own people in it. Nobody reviews their own access. You send the files yourself.
2. **Bring back.** Load the answers. You can copy a reminder, move the due date or hand items to someone else.
3. **Remove.** Everything marked Remove goes through the normal check and confirm step.
4. **Sign off.** The tool checks AD again, saves the evidence and locks the review.

![Access review: answers are back and one removal is waiting](docs/access-review.png)

## Compliance

Checklists for ISO 27001:2022, PCI DSS 4.0.1, SOX and CIS Controls 8.1 are built in, and you can write your own. Each requirement shows its latest evidence, what is still open and whether it is out of date.

![Compliance: each requirement with its status and evidence](docs/compliance.png)

The requirements are short summaries, so check the wording in your own copy of the standard. The tool collects evidence about Active Directory. It does not make a company compliant: policies, approvals and multi-factor sign-in need other evidence.

## Look up

For quick questions. Search by name, account, email or employee ID, paste a list, or load an Excel or CSV file. You get details, groups, members and managers, for one or for hundreds, ready to export.

![Look up: members of two groups, with columns to choose from](docs/look-up.png)

## Is it safe?

- It runs as you, and can never do more than your own account.
- It never reads, asks for or stores a password.
- It talks only to your domain controllers. No telemetry, no cloud.
- It never creates or deletes accounts or groups, and never changes your own account.
- `-ReadOnly` turns every change off, for people who should only audit.

How it works, how to check your download and how to report a problem are in the [security policy](SECURITY.md).

<details>
<summary><b>Several domains</b></summary>

Under **Domains**, add domains by hand or select **Find domains** to list your forest and trusted domains. Audits and look ups then cover every domain on the list, and nested members are followed from one domain to another. If a domain cannot be reached, results say **Incomplete**. Only names are remembered, never passwords.

</details>

<details>
<summary><b>Run it without the window</b></summary>

```powershell
.\FyzAudit.ps1 -Type Service -OutputPath C:\Audits -NoOpen
.\FyzAudit.ps1 -Type Group -Name 'ERP-Admins','Finance-RW' -OutputPath C:\Audits
.\FyzAudit.ps1 -Type User -NameFile .\users.txt
.\FyzAudit.ps1 -Type Inactive -Include Both -StaleDays 120
.\FyzAudit.ps1 -Type Leaver -LeaverFile .\hr.xlsx -DateOrder Month
.\FyzAudit.ps1 -Type Service -Server corp.example,emea.corp.example -Framework ISO27001
.\FyzAudit.ps1 -Saved 'Monthly service accounts' -NoOpen
```

These only audit. Changes can be made only in the window.

</details>

<details>
<summary><b>Test it in a lab</b></summary>

The [`lab`](lab) folder builds a small Active Directory in Azure or on your own virtual machines, with made-up people and security flaws planted on purpose, then checks all ten audits against an answer key. **Only for new, empty machines.** It makes a domain unsafe on purpose and changes the clock.

</details>

<details>
<summary><b>How service accounts are found</b></summary>

By any of these: a registered service name (SPN), being a managed service account, or a name that begins with one of your prefixes. The option **Also find hidden service accounts** adds every account whose password never expires.

</details>

## Limits

- It is made for Active Directory. Entra ID is not supported.
- It is new. I have tested it in my own lab domain, but it is not yet widely used on real company domains. Try it in a lab or with `-ReadOnly` first.
- Some settings are hidden from ordinary accounts. The report says so when that happens.
- The date an account was disabled is when its settings last changed, so treat it as a guide.
- Least privilege reads permissions on the domain, its OUs and the admin template, not on every single object.
- Last sign-in can be up to 14 days behind.
- File hashes show that something changed. They do not prove who ran the audit.

## Ideas and feedback

I want to make this better. [Open a ticket](https://github.com/Fyzur/fyzaudit/issues/new/choose) with an idea, a problem or a question. I make all the code changes myself, so [pull requests are not accepted](CONTRIBUTING.md).

## License and credit

Created by **Fyzur Rahman**. Copyright 2026 Fyzur Rahman.

Free to use under the [Apache License 2.0](LICENSE), at home and at work. You may change your own copy. If you share it, changed or not, keep the license and the [NOTICE](NOTICE) file with the credit, and say which files you changed. The name FyzAudit and the logo are not part of the license, so give your own version another name.
