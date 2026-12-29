# Everything in the lab: people, groups, planted flaws, and what FyzAudit should find.
# The build script and the checking script both read this file, so they cannot disagree.
# All ages are in days. Nobody here is real.

$e = [string][char]0xE9

@{
    Domain  = 'corp.test'
    NetBios = 'CORP'
    Root    = 'FyzLab'

    # SignIn: how many days ago the account signs in. Password: age of the password, if newer than the account.
    Users   = @(
        @{ Sam = 'mreyes'; Name = 'Reyes, Maria'; Title = 'Finance Director'; Dept = 'Finance'; Created = 900; SignIn = 1 }
        @{ Sam = 'kito'; Name = 'Ito, Kenji'; Title = 'IT Manager'; Dept = 'IT'; Created = 900; SignIn = 1 }
        @{ Sam = 'dcole'; Name = 'Cole, Dana'; Title = 'AP Manager'; Dept = 'Finance'; Manager = 'mreyes'; Created = 900; SignIn = 1 }
        @{ Sam = 'hbaker'; Name = 'Baker, Holly'; Title = 'Payroll Lead'; Dept = 'HR'; Manager = 'mreyes'; Created = 900; SignIn = 1 }
        @{ Sam = 'tnguyen'; Name = 'Nguyen, Tim'; Title = 'AP Specialist'; Dept = 'Finance'; Manager = 'dcole'; Created = 900; SignIn = 1 }
        @{ Sam = 'okafor'; Name = 'Okafor, Chidi'; Title = 'Financial Analyst'; Dept = 'Finance'; Manager = 'mreyes'; Created = 900; SignIn = 1 }
        @{ Sam = 'slopez'; Name = 'Lopez, Sara'; Title = 'Financial Analyst'; Dept = 'Finance'; Manager = 'mreyes'; Created = 900; SignIn = 1 }
        @{ Sam = 'sobrien'; Name = "O'Brien, S${e}an"; Title = 'Accountant'; Dept = 'Finance'; Manager = 'mreyes'; Created = 900; SignIn = 1 }
        @{ Sam = 'jsmith'; Name = 'Smith, Jordan'; Title = 'Contractor'; Dept = 'Finance'; Manager = 'dcole'; Created = 400; SignIn = 40; Expired = 38 }
        @{ Sam = 'lbrandt'; Name = 'Brandt, Lena'; Title = 'AP Specialist'; Dept = 'Finance'; Manager = 'dcole'; Created = 900; SignIn = 212; Disabled = 188 }
        @{ Sam = 'fpark'; Name = 'Park, Finn'; Title = 'AP Specialist'; Dept = 'Finance'; Manager = 'dcole'; Created = 900; SignIn = 101; Disabled = 100 }
        @{ Sam = 'newhire'; Name = 'Lund, Freya'; Title = 'AP Specialist'; Dept = 'Finance'; Manager = 'dcole'; Created = 6 }
        @{ Sam = 'pwalsh'; Name = 'Walsh, Peter'; Title = 'Systems Engineer'; Dept = 'IT'; Manager = 'kito'; Created = 900; SignIn = 1; NeverExpires = $true }
        @{ Sam = 'agarcia'; Name = 'Garcia, Ana'; Title = 'Database Administrator'; Dept = 'IT'; Manager = 'kito'; Created = 900; SignIn = 147 }
        @{ Sam = 'rpatel'; Name = 'Patel, Ravi'; Title = 'Help Desk Analyst'; Dept = 'IT'; Manager = 'kito'; Created = 900; SignIn = 1 }
        @{ Sam = 'omarsh'; Name = 'Marsh, Owen'; Title = 'Payroll Specialist'; Dept = 'HR'; Manager = 'hbaker'; Created = 400 }
        @{ Sam = 'aquinn'; Name = 'Quinn, Avery'; Title = 'Legal Counsel'; Dept = 'Legal'; Manager = 'mreyes'; Created = 400; SignIn = 1 }
        @{ Sam = 'auditor'; Name = 'Auditor, Alex'; Title = 'Security Auditor'; Dept = 'Audit'; Manager = 'mreyes'; Created = 400; SignIn = 1 }

        @{ Sam = 'svc-sqlprod'; Name = 'svc-sqlprod'; Service = $true; Created = 900; Password = 800; SignIn = 1; NeverExpires = $true; Spn = 'MSSQLSvc/sql01.corp.test:1433' }
        @{ Sam = 'svc-backup'; Name = 'svc-backup'; Service = $true; Manager = 'kito'; Created = 900; Password = 800; SignIn = 1; NeverExpires = $true; Spn = 'backup/bkp01.corp.test'; Delegation = 'Any'; Description = 'Nightly backup jobs' }
        @{ Sam = 'svc-erpsync'; Name = 'svc-erpsync'; Service = $true; Created = 900; Password = 40; SignIn = 1; NeverExpires = $true; Spn = 'HTTP/erp.corp.test' }
        @{ Sam = 'svc-oldcrm'; Name = 'svc-oldcrm'; Service = $true; Created = 900; SignIn = 400; Description = 'Old CRM connector' }
        @{ Sam = 'svc-legacy'; Name = 'svc-legacy'; Service = $true; Manager = 'kito'; Created = 900; Password = 40; SignIn = 1; NoPreauth = $true; Encryption = 4 }
        @{ Sam = 'svc-scan'; Name = 'svc-scan'; Service = $true; Manager = 'kito'; Created = 400; Password = 40; SignIn = 1; Reversible = $true }
        @{ Sam = 'svc-kiosk'; Name = 'svc-kiosk'; Service = $true; Manager = 'kito'; Created = 400; Password = 40; SignIn = 1; NoPassword = $true }
        @{ Sam = 'svc-web'; Name = 'svc-web'; Service = $true; Manager = 'kito'; Created = 400; Password = 40; SignIn = 1; Spn = 'HTTP/portal.corp.test'; Delegation = 'MSSQLSvc/sql01.corp.test:1433' }
        @{ Sam = 'sa-print'; Name = 'sa-print'; Service = $true; Created = 900; SignIn = 800; Disabled = 400 }
        # No service prefix and no SPN. Only "Also find hidden service accounts" should show it.
        @{ Sam = 'reports'; Name = 'reports'; Service = $true; Manager = 'mreyes'; Created = 400; Password = 40; SignIn = 1; NeverExpires = $true }
    )

    Computers = @(
        @{ Name = 'WS-1042'; Created = 400 }
    )
    Gmsa    = 'gmsa-report'

    # Members can be users, groups, computers or a well-known SID. Groups are listed so nested ones come later.
    Groups  = @(
        @{ Name = 'ERP-Payments-Approve'; Description = 'Can approve vendor payments in the ERP'; Owner = 'mreyes'; Members = 'dcole', 'Finance-Leads', 'ERP-Admins', 'svc-erpsync' }
        @{ Name = 'Finance-Leads'; Description = 'Finance leadership'; Members = 'mreyes', 'dcole', 'AP-Team' }
        @{ Name = 'AP-Team'; Description = 'Accounts payable'; Members = 'tnguyen', 'lbrandt', 'fpark', 'jsmith', 'newhire', 'Finance-Leads' }
        @{ Name = 'ERP-Admins'; Description = 'ERP administrators'; Members = 'pwalsh', 'agarcia', 'gmsa-report' }
        @{ Name = 'Vendor-Create'; Description = 'Can create new vendors in the ERP'; Owner = 'mreyes'; Members = 'tnguyen', 'dcole' }
        @{ Name = 'Payroll-Files-RW'; Description = 'Read and write on the payroll share'; Owner = 'hbaker'; Members = 'hbaker', 'omarsh', 'okafor', 'Payroll-Temp' }
        @{ Name = 'Payroll-Temp'; Description = 'Temporary access from the 2024 migration'; Members = 'S-1-5-11', 'S-1-5-4' }
        @{ Name = 'Global-Reports'; Description = 'Company-wide finance reports'; Owner = 'mreyes'; Members = @('okafor') }
        @{ Name = 'Secret-Project'; Description = 'Has one member the auditor is not allowed to see'; Owner = 'mreyes'; Members = 'aquinn', 'mreyes' }
        @{ Name = 'Helpdesk'; Description = 'First-line support'; Owner = 'kito'; Members = @('rpatel') }
        @{ Name = 'Printer-Admins'; Description = 'Manages the print servers'; Owner = 'kito'; Members = 'sa-print', 'svc-oldcrm' }
        @{ Name = 'Project-Falcon'; Members = @() }
        @{ Name = 'Sales (EU) Team #1'; Description = 'A name with characters that break careless tools'; Owner = 'mreyes'; Members = 'sobrien', 'slopez' }
        @{ Name = 'Reports-Read'; Description = 'Finance reports'; Owner = 'mreyes'; Members = @('slopez') }
        @{ Name = 'Budget-Edit'; Description = 'Budget files'; Owner = 'mreyes'; Members = @('slopez') }
        @{ Name = 'Tax-Archive'; Description = 'Old tax files'; Owner = 'mreyes'; Members = @('slopez') }
        @{ Name = 'Invoices-Read'; Description = 'Invoice archive'; Owner = 'mreyes'; Members = @('slopez') }
        @{ Name = 'Auditors'; Description = 'Read-only auditors'; Owner = 'mreyes'; Members = @('auditor') }
        @{ Name = 'Lab-RemoteUsers'; Description = 'May sign in to WS01'; Owner = 'kito'; Members = 'auditor', 'hbaker' }
    )
    # Built-in groups that get extra members.
    Admins  = @{ 'Domain Admins' = 'kito', 'pwalsh', 'agarcia', 'svc-sqlprod'; 'Backup Operators' = @('svc-backup') }

    # Rights given out quietly, outside the admin groups. Where: Root, or an OU under FyzLab.
    Rights  = @(
        @{ Who = 'Helpdesk'; Right = 'ResetPassword'; Where = 'Staff' }
        @{ Who = 'svc-oldcrm'; Right = 'Replicate'; Where = 'Root' }
        @{ Who = 'okafor'; Right = 'EditMembers'; Where = 'Groups' }
    )
    # Right on one group only, so you can test a person who may fix one group and no other.
    OneGroup = @{ Who = 'hbaker'; Group = 'Payroll-Files-RW' }
    Hidden  = @{ Who = 'aquinn'; From = 'Auditors' }

    Leavers = @(
        @{ Sam = 'lbrandt'; Left = 200 }
        @{ Sam = 'fpark'; Left = 100 }
        @{ Sam = 'jsmith'; Left = 60 }
        @{ Sam = 'tnguyen'; Left = -10 }
        @{ Id = '99999'; Name = 'Farrow, Neil'; Left = 35 }
    )
    Pair    = 'ERP-Payments-Approve + Vendor-Create'
    AuditGroups = 'ERP-Payments-Approve', 'Payroll-Files-RW', 'Secret-Project', 'Sales (EU) Team #1'

    # What each audit must find. As = 'auditor' means it only shows for the ordinary auditor account.
    Expect  = @(
        @{ Audit = 'Service'; Who = 'svc-sqlprod'; Find = 'Privileged', 'OldPassword', 'PasswordNeverExpires', 'NoOwner' }
        @{ Audit = 'Service'; Who = 'svc-backup'; Find = 'Privileged', 'OldPassword', 'UnconstrainedDelegation', 'ServiceAccount' }
        @{ Audit = 'Service'; Who = 'svc-erpsync'; Find = 'PasswordNeverExpires', 'NoOwner' }
        @{ Audit = 'Service'; Who = 'svc-oldcrm'; Find = 'Stale', 'OldPassword', 'NoOwner' }
        @{ Audit = 'Service'; Who = 'svc-legacy'; Find = 'NoPreauth', 'WeakEncryption' }
        @{ Audit = 'Service'; Who = 'svc-scan'; Find = @('ReversiblePassword') }
        @{ Audit = 'Service'; Who = 'svc-kiosk'; Find = @('PasswordNotRequired') }
        @{ Audit = 'Service'; Who = 'svc-web'; Find = @('ProtocolTransition') }
        @{ Audit = 'Service'; Who = 'sa-print'; Find = 'Disabled', 'NoOwner' }
        @{ Audit = 'Service'; Who = 'gmsa-report'; Find = @() }
        @{ Audit = 'Service'; Who = 'reports'; Absent = $true }
        @{ Audit = 'Service'; Who = 'krbtgt'; Absent = $true }

        @{ Audit = 'Leaver'; Who = 'jsmith'; Find = 'LeaverActive', 'LeaverSignedIn', 'LeaverGroups' }
        @{ Audit = 'Leaver'; Who = 'lbrandt'; Find = 'LeaverLate', 'LeaverGroups' }
        @{ Audit = 'Leaver'; Who = 'fpark'; Find = @('LeaverGroups'); Not = @('LeaverLate') }
        @{ Audit = 'Leaver'; Who = 'tnguyen'; Find = @(); Clean = $true }
        @{ Audit = 'Leaver'; Who = 'Farrow, Neil'; Find = @(); Clean = $true }

        @{ Audit = 'Inactive'; Who = 'agarcia'; Find = 'Stale', 'Privileged' }
        @{ Audit = 'Inactive'; Who = 'omarsh'; Find = @('NeverSignedIn') }
        @{ Audit = 'Inactive'; Who = 'newhire'; Absent = $true }
        @{ Audit = 'Inactive'; Who = 'WS-1042'; Find = @('NeverSignedIn') }

        @{ Audit = 'Disabled'; Who = 'lbrandt'; Find = @('Disabled') }
        @{ Audit = 'Disabled'; Who = 'sa-print'; Find = @('Disabled') }
        @{ Audit = 'Disabled'; Who = 'jsmith'; Absent = $true }

        @{ Audit = 'Group'; Who = 'lbrandt'; Find = @('Disabled') }
        @{ Audit = 'Group'; Who = 'jsmith'; Find = @('Expired') }
        @{ Audit = 'Group'; Who = 'mreyes'; Find = @('NoManager') }
        @{ Audit = 'Group'; Who = 'tnguyen'; Find = @(); Clean = $true }
        @{ Audit = 'Group'; Who = 'Authenticated Users'; Find = @('BroadAccess') }
        @{ Audit = 'Group'; Who = 'S-1-5-4'; Find = @('External') }
        @{ Audit = 'Group'; Who = "O'Brien, S${e}an"; Find = @(); Clean = $true }
        @{ Audit = 'Group'; Who = 'Quinn, Avery'; Find = @('NotReadable'); As = 'auditor' }

        @{ Audit = 'User'; Who = 'pwalsh'; Find = @('AdminGroup') }

        @{ Audit = 'Admin'; Who = 'svc-sqlprod'; Find = 'OldPassword', 'NoOwner' }
        @{ Audit = 'Admin'; Who = 'svc-backup'; Find = @('UnconstrainedDelegation') }
        @{ Audit = 'Admin'; Who = 'agarcia'; Find = @('Stale') }
        @{ Audit = 'Admin'; Who = 'rpatel'; Absent = $true }

        @{ Audit = 'Privilege'; Who = 'pwalsh'; Find = @('EverydayAdmin') }
        @{ Audit = 'Privilege'; Who = 'rpatel'; Find = @('DirectRight') }
        @{ Audit = 'Privilege'; Who = 'svc-oldcrm'; Find = @('DirectRight') }
        @{ Audit = 'Privilege'; Who = 'okafor'; Find = @('DirectRight') }
        @{ Audit = 'Privilege'; Who = 'dcole'; Find = @('ToxicPair') }
        @{ Audit = 'Privilege'; Who = 'tnguyen'; Find = @('ToxicPair') }
        @{ Audit = 'Privilege'; Who = 'slopez'; Find = @('Outlier') }
        @{ Audit = 'Privilege'; Who = 'sobrien'; Absent = $true }

        @{ Audit = 'GroupHealth'; Who = 'Project-Falcon'; Find = 'EmptyGroup', 'NoGroupOwner', 'NoDescription' }
        @{ Audit = 'GroupHealth'; Who = 'AP-Team'; Find = @('NoGroupOwner') }
        @{ Audit = 'GroupHealth'; Who = 'Helpdesk'; Find = @(); Clean = $true }

        @{ Audit = 'Domain'; Who = 'Shortest password allowed'; Find = @('PasswordSetting') }
        @{ Audit = 'Domain'; Who = 'Lockout after wrong passwords'; Find = @('PasswordSetting') }
        @{ Audit = 'Domain'; Who = 'Old passwords remembered'; Find = @('PasswordSetting') }
        @{ Audit = 'Domain'; Who = 'Passwords in group policy files'; Find = @('PasswordSetting') }
        @{ Audit = 'Domain'; Who = 'Local admin passwords managed (LAPS)'; Find = @('PasswordSetting') }
        @{ Audit = 'Domain'; Who = 'krbtgt password age'; Find = @('DomainSetting') }
        @{ Audit = 'Domain'; Who = 'Computers any user can add'; Find = @('DomainSetting') }
        @{ Audit = 'Domain'; Who = 'AD recycle bin'; Find = @('DomainSetting') }
        @{ Audit = 'Domain'; Who = 'Password complexity'; Find = @(); Clean = $true }
        @{ Audit = 'Domain'; Who = 'Guest account'; Find = @(); Clean = $true }
    )
}
