# Decides what a reviewer should look at first, says why in plain words, and suggests what to do.

$script:BroadSids = @{
    'S-1-1-0'  = 'Everyone'
    'S-1-5-7'  = 'Anonymous Logon'
    'S-1-5-11' = 'Authenticated Users'
}

# What each finding is called on screen, in the order it is listed.
$script:FlagNames = [ordered]@{
    LeaverSignedIn = 'Signed in after leaving'; LeaverActive = 'Left, but still active'; AdminGroup = 'Gives admin rights'; ToxicPair = 'Holds two groups that should not mix'; EverydayAdmin = 'Everyday account with admin rights'; DirectRight = 'Has rights outside the admin groups'
    UnconstrainedDelegation = 'Can act as anyone (unconstrained delegation)'; NoPreauth = 'Password can be guessed offline (no pre-authentication)'; ReversiblePassword = 'Password stored in readable form'; OldPassword = 'Old password'
    WeakEncryption = 'Only old encryption'; ProtocolTransition = 'Can sign in as other users'; PasswordSetting = 'Weak password setting'; DomainSetting = 'Risky domain setting'; NoOwner = 'Service account without an owner'; EmptyGroup = 'Empty group'
    NoGroupOwner = 'No owner recorded'; NoDescription = 'No description'; BroadAccess = 'Open to almost everyone'; Disabled = 'Disabled, but still has access'; Expired = 'Expired, but still has access'; LeaverLate = 'Disabled late'; LeaverGroups = 'Left, but still in groups'
    PasswordNotRequired = 'Allowed to have no password'; DetailsHidden = 'Details hidden from you'; NotReadable = 'Could not be read'; Privileged = 'Has admin rights'; Outlier = 'Far more access than teammates'; Stale = 'No recent sign-in'; NeverSignedIn = 'Never signed in'
    PasswordNeverExpires = 'Password never expires'; External = 'From another trusted domain'; ServiceAccount = 'Service account'; NoManager = 'No manager recorded'
}

$script:FlagAdvice = @{
    DetailsHidden = 'Run this again with an account that can read all details. Until then, do not count this account as safe.'
    NotReadable = 'Look the account up in its own domain before you sign off.'
    BroadAccess             = 'Replace it with a group that holds only the people who need this.'
    External                = 'Ask the other domain''s admins to confirm the account is still active.'
    AdminGroup              = 'Confirm this person still needs admin rights.'
    Privileged              = 'Confirm the admin rights are needed. Everyday accounts should not be admins.'
    Disabled                = 'Remove the access. A disabled account does not need it, and it returns if the account is enabled again.'
    Expired                 = 'Remove the access, or extend the account if the person is still working.'
    PasswordNotRequired     = 'Turn this setting off and set a strong password.'
    Stale                   = 'Ask the owner if it is still used. If not, disable the account.'
    NeverSignedIn           = 'Ask who requested it. If nobody needs it, disable the account.'
    PasswordNeverExpires    = 'Move to a managed service account, or set a date to change the password.'
    ServiceAccount          = 'Confirm what uses it and who owns it.'
    NoOwner                 = 'Find who runs the service and record them as the manager in AD.'
    OldPassword             = 'Change the password with the service owner, or move to a managed service account that changes its own.'
    WeakEncryption          = 'Allow AES encryption on the account, then change its password.'
    UnconstrainedDelegation = 'Replace with constrained delegation. Until then, treat this account like a domain admin.'
    ProtocolTransition      = 'Check that the services listed for delegation are still right.'
    NoPreauth               = 'Turn Kerberos pre-authentication back on.'
    ReversiblePassword      = 'Turn this setting off, then change the password.'
    NoManager               = 'Record a manager in AD so someone can review this access.'
    EmptyGroup              = 'If nothing uses the group, retire it.'
    NoGroupOwner            = 'Record an owner so someone can approve and review its members.'
    NoDescription           = 'Write down what the group gives access to.'
    LeaverActive            = 'Disable the account today and remove its access.'
    LeaverSignedIn          = 'Treat this as a possible incident. Find out who used the account and what they did.'
    LeaverLate              = 'Find out why it took so long, and fix the step that was missed.'
    LeaverGroups            = 'Remove the leftover groups so the access cannot come back.'
    DirectRight             = 'Confirm the right is needed. If not, remove it from the OU''s security settings.'
    EverydayAdmin           = 'Give this person a separate admin account, and take the rights off the one they use for email.'
    Outlier                 = 'Compare with their teammates and remove what is left over from earlier jobs.'
    ToxicPair               = 'Remove one of the two, or record who accepted the risk and what watches over it.'
    PasswordSetting         = 'Change it in the domain password policy.'
    DomainSetting           = 'Plan the change with your AD team.'
}

function New-AuditFlag {
    param([string]$Code, [ValidateSet('High', 'Review', 'Info')][string]$Level, [string]$Reason)
    [PSCustomObject]@{ Code = $Code; Level = $Level; Reason = $Reason; Advice = [string]$script:FlagAdvice[$Code]; Control = '' }
}

function Get-AccountKind {
    param($Person, [string]$ServicePattern)
    switch -Regex ($Person.Class) {
        '^unresolved$' { return 'Unreadable' }
        '^foreignSecurityPrincipal$' { return 'External' }
        '^msDS-.*ManagedServiceAccount$' { return 'Managed service' }
        '^computer$' { return 'Computer' }
        '^contact$' { return 'Contact' }
    }
    if (@($Person.Spns).Count -or ($ServicePattern -and $Person.Account -match $ServicePattern)) { return 'Service' }
    'User'
}

function Get-AccountFlag {
    param($Person, [string]$Kind, [string[]]$PrivilegedGroups, [int]$StaleDays, [int]$PasswordDays = 365, [DateTime]$Now)

    if ($Kind -eq 'Unreadable') { return New-AuditFlag 'NotReadable' 'High' 'AD lists this member but its details could not be read.' }
    if ($Kind -eq 'External') {
        if ($script:BroadSids.ContainsKey($Person.Name)) {
            return New-AuditFlag 'BroadAccess' 'High' "$($script:BroadSids[$Person.Name]) is a member, which gives access to far more people than this list can show."
        }
        return New-AuditFlag 'External' 'Review' 'This account comes from another trusted domain.'
    }
    if ($Kind -eq 'Contact') { return }
    if ($Person.Hidden) {
        if (@($PrivilegedGroups | Where-Object { $_ }).Count) { New-AuditFlag 'Privileged' 'High' "Has admin rights through $($PrivilegedGroups -join ', ')." }
        return New-AuditFlag 'DetailsHidden' 'High' 'AD hides from you whether this account is turned on, its password settings and its last sign-in, so it could not be checked.'
    }

    $service = $Kind -eq 'Service'
    $privileged = @($PrivilegedGroups | Where-Object { $_ }).Count -gt 0
    $raised = 'Review'
    if ($privileged) { $raised = 'High' }
    $control = $Person.Control
    $disabled = [bool]($control -band 0x2)

    if ($privileged) {
        $level = 'Review'
        if ($service) { $level = 'High' }
        New-AuditFlag 'Privileged' $level "Has admin rights through $($PrivilegedGroups -join ', ')."
    }
    if ($disabled) { New-AuditFlag 'Disabled' 'High' 'The account is disabled but still holds this access.' }
    if ($Person.Expires -and $Person.Expires -lt $Now) { New-AuditFlag 'Expired' 'High' "The account expired on $(Format-AuditDate $Person.Expires) but still holds this access." }
    if ($control -band 0x20 -and $Kind -ne 'Computer') { New-AuditFlag 'PasswordNotRequired' 'High' 'The account is allowed to have no password.' }

    if (-not $disabled) {
        # Domain controllers (0x2000) always have this setting, so it only matters elsewhere.
        if ($control -band 0x80000 -and -not ($control -band 0x2000)) { New-AuditFlag 'UnconstrainedDelegation' 'High' 'It can act as anyone who connects to it, on any system in the domain (unconstrained delegation).' }
        if ($control -band 0x400000) { New-AuditFlag 'NoPreauth' 'High' 'Anyone on the network can request data encrypted with its password and try to guess it offline (pre-authentication is off).' }
        if ($control -band 0x80) { New-AuditFlag 'ReversiblePassword' 'High' 'Its password is stored in a form that can be turned back into plain text.' }
        if ($control -band 0x1000000) { New-AuditFlag 'ProtocolTransition' 'Review' 'It can sign in to certain services as other users without their password.' }
        if ($Person.Encryption -and -not ($Person.Encryption -band 0x18)) { New-AuditFlag 'WeakEncryption' $raised 'It only allows old encryption (RC4 or DES).' }

        $limit = $Now.AddDays(-$StaleDays)
        if ($Person.LastLogon) {
            if ($Person.LastLogon -lt $limit) { New-AuditFlag 'Stale' $raised "No sign-in for $([int][Math]::Floor(($Now - $Person.LastLogon).TotalDays)) days." }
        }
        elseif ($Person.Created -and ([DateTime]$Person.Created).ToUniversalTime() -lt $limit) {
            New-AuditFlag 'NeverSignedIn' $raised "Created on $(Format-AuditDate $Person.Created) and has never signed in."
        }
        if ($Person.PasswordSet -and ($service -or ($privileged -and $Kind -eq 'User'))) {
            $age = [int][Math]::Floor(($Now - $Person.PasswordSet).TotalDays)
            if ($age -gt $PasswordDays) {
                $level = $raised; $text = "The password is $age days old."
                if (@($Person.Spns).Count) { $level = 'High'; $text += ' Any domain user can request a ticket for this service and try to guess the password offline (Kerberoasting).' }
                New-AuditFlag 'OldPassword' $level $text
            }
        }
    }
    if ($control -band 0x10000) { New-AuditFlag 'PasswordNeverExpires' $raised 'The password is set to never expire.' }

    if ($service) {
        if ($Person.ManagerDN -or $Person.OwnerDN) { New-AuditFlag 'ServiceAccount' 'Info' 'This is a service account.' }
        else { New-AuditFlag 'NoOwner' 'Review' 'This is a service account with no owner recorded.' }
    }
    elseif ($Kind -eq 'User' -and -not $Person.ManagerDN) { New-AuditFlag 'NoManager' 'Info' 'No manager is recorded, so there is nobody obvious to review this access.' }
}

function Get-HighestLevel {
    param($Flags)
    foreach ($level in 'High', 'Review', 'Info') {
        if (@($Flags | Where-Object { $_.Level -eq $level }).Count) { return $level }
    }
    'OK'
}

function ConvertTo-AuditRow {
    # One result line. Group audits add the group and path; account audits leave them empty.
    param($Person, [string[]]$PrivilegedGroups, [int]$StaleDays, [int]$PasswordDays = 365, [DateTime]$Now, [string]$ServicePattern, [string[]]$SkipFlag)
    $kind = Get-AccountKind -Person $Person -ServicePattern $ServicePattern
    $flags = @(Get-AccountFlag -Person $Person -Kind $kind -PrivilegedGroups $PrivilegedGroups -StaleDays $StaleDays -PasswordDays $PasswordDays -Now $Now | Where-Object { $SkipFlag -notcontains $_.Code })
    $name = $Person.DisplayName
    if (-not $name) { $name = $Person.Name }
    if ($kind -eq 'External' -and $script:BroadSids.ContainsKey($Person.Name)) { $name = $script:BroadSids[$Person.Name] }
    $status = 'Enabled'
    if ($kind -in 'Unreadable', 'External', 'Contact' -or $Person.Hidden) { $status = 'Unknown' }
    elseif ($Person.Control -band 0x2) { $status = 'Disabled' }
    $owner = $Person.ManagerDN
    if (-not $owner) { $owner = $Person.OwnerDN }
    # "MSSQLSvc/sql01.corp.example:1433" reads better as "MSSQLSvc on sql01.corp.example".
    $services = @($Person.Spns | ForEach-Object { $part = $_ -split '/'; if ($part.Count -gt 1) { "$($part[0]) on $(($part[1] -split ':')[0])" } else { $_ } } | Select-Object -Unique)

    [PSCustomObject][ordered]@{
        Group = ''; Name = $name; Account = $Person.Account; EmployeeID = $Person.EmployeeID; Kind = $kind; Status = $status
        Access = ''; Paths = @(); Level = Get-HighestLevel $flags; Flags = $flags
        Services = $services -join '; '; AdminThrough = @($PrivilegedGroups | Where-Object { $_ }) -join ', '; GroupCount = @($Person.Groups).Count
        Title = $Person.Title; Department = $Person.Department; Manager = Get-NameFromDN $owner; Email = $Person.Email
        LeftOn = ''; DisabledOn = Format-AuditDate $Person.DisabledOn; LastLogon = Format-AuditDate $Person.LastLogon; PasswordSet = Format-AuditDate $Person.PasswordSet; Created = Format-AuditDate $Person.Created
        Description = $Person.Description; Domain = Get-DnsFromDN $Person.DN; DN = $Person.DN; ManagerDN = $owner; Extra = $Person.Extra
    }
}

function ConvertTo-AccessRow {
    param($Access, $Row, $PrivilegedMap, [int]$StaleDays, [int]$PasswordDays = 365, [DateTime]$Now, [string]$ServicePattern, [string[]]$SkipFlag)
    $groups = @()
    if ($PrivilegedMap.ContainsKey($Row.Person.DN)) { $groups = @($PrivilegedMap[$Row.Person.DN] | Select-Object -Unique) }
    $result = ConvertTo-AuditRow -Person $Row.Person -PrivilegedGroups $groups -StaleDays $StaleDays -PasswordDays $PasswordDays -Now $Now -ServicePattern $ServicePattern -SkipFlag $SkipFlag
    $result.Group = $Access.Group.Name
    $result.Paths = @($Row.Paths.ToArray())
    $result.Access = 'Direct'
    if ($Row.Nested) { $result.Access = 'Nested' }
    if ($Row.Nested -and $Row.Direct) { $result.Access = 'Direct and nested' }
    $result
}
