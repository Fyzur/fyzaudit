@{
    RootModule        = 'FyzAudit.psm1'
    ModuleVersion     = '2.2.0'
    GUID              = '2c9e61d7-84ab-4f0b-b1d5-0e7a93f4c8d2'
    Author            = 'Fyzur Rahman'
    Copyright         = '(c) 2026 Fyzur Rahman. Licensed under the Apache License 2.0.'
    Description       = 'Active Directory audits and access cleanup: groups, users, service accounts and admin rights.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Start-AuditApp'
        'Connect-AuditDirectory'
        'Find-AuditDomain'
        'New-AuditPackage'
        'Get-AuditFolder'
        'Get-SavedAudit'
        'Import-LeaverList'
        'Test-AuditPackage'
        'Get-AuditHistory'
        'Get-DirectoryLookup'
        'Get-GroupAccess'
        'Get-UserGroupAccess'
        'Test-GroupAccess'
        'Get-AccountSummary'
        'Resolve-DeviceAddress'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
    PrivateData       = @{
        PSData = @{
            Tags       = @('ActiveDirectory', 'Audit', 'AccessReview', 'IAM', 'GRC')
            LicenseUri = 'https://github.com/Fyzur/fyzaudit/blob/main/LICENSE'
            ProjectUri = 'https://github.com/Fyzur/fyzaudit'
        }
    }
}
