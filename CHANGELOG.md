# Changelog

## 2.2.0

First public release.

- Free and open source under the Apache License 2.0
- About page with who made it, searchable questions, and a way to suggest something or open a ticket
- Security policy, download checks, a website and a full video tour

## 2.1.0

- New audit: a tile for each audit, and a page that keeps required, optional and compliance apart
- Ready-made checks, custom audits, and several audits in one go
- Fix access: work on one user or group. Add or remove members, disable or enable, and correct the title, department, manager, owner or description
- Access reviews: start from groups, copy reminders, move the due date, hand items to someone else
- Back button on every page, clearer dark theme, and more on the About page
- Excel and CSV lists with templates, for users and groups
- Fixed: accounts whose details AD hides were shown as enabled. They are now Unknown, the audit is Incomplete, and the tool says how to fix it
- Fixed: members could show as unreadable although they were in the same domain
- Fixed: suggestions in Look up appeared beside the box and ran together, and emails gave none
- Fixed: pressing Enter in a search box could miss the person shown in the list

## 2.0.1

- Lab kit in `lab`: builds a test domain with planted flaws and checks the tool against an answer key
- Fixed: the Disabled audit listed Guest and krbtgt, which AD disables itself
- Fixed: Domain settings said there were no extra password policies when your account is not allowed to see them
- Fixed: Leavers now says so when your account cannot read when accounts were disabled, instead of missing late ones quietly
- Fixed: Least privilege missed people who can change group members through the older Membership right

## 2.0.0

- Three new audits: leavers (from HR's Excel or CSV list), least privilege and domain settings
- Compliance checklists for ISO 27001, PCI DSS, SOX and CIS Controls, and your own, with an evidence list to export
- Access reviews: a file for each manager or owner, answers back in, proof of removal and sign-off
- My audits: save an audit and run it again, in the window or from a scheduled task
- Reports show what changed since the same audit last ran
- Several domains at once, with members followed from one to another
- Home page, clearer menu, new logo and new font
- Fixed: members that cannot be read were missing from Fix access

## 1.1.0

- Look up: details, groups, members and managers for many users or groups at once, with a choice of rows and columns, and export to Excel or CSV
- Accounts in a report's overview show their names instead of initials

## 1.0.0

- Seven audits: service accounts, groups, users, admin rights, inactive accounts, disabled accounts and group health
- Fix access: remove members, disable accounts, and put changes back, with a permission check before every change
- Excel workbook, HTML report and CSV files for every audit
- History of every audit and change, with Excel export
- Read-only mode, demo company and About page
