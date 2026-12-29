# What each framework asks about AD, which audit answers it, and which findings belong to it.
# These are plain-language summaries to help you prepare. Check the wording against your own copy of the standard.

$script:Frameworks = [ordered]@{
    ISO27001 = @{
        Name = 'ISO 27001:2022'; StaleDays = 90; FreshDays = 365; Note = 'ISO sets no day limits. It checks that you follow your own policy, so set the numbers your policy gives.'
        Controls = @(
            @{ Ref = 'A.5.3'; Pairs = $true; Text = 'One person should not hold duties that conflict.'; Type = 'Privilege'; Codes = 'ToxicPair' }
            @{ Ref = 'A.5.15'; Text = 'Access follows approved rules, based on need.'; Type = 'Group'; Codes = 'BroadAccess NotReadable External EmptyGroup NoDescription' }
            @{ Ref = 'A.5.16'; Text = 'Every identity, including service accounts, has an owner.'; Type = 'Service'; Codes = 'NoOwner ServiceAccount NoManager NoGroupOwner' }
            @{ Ref = 'A.5.17'; Text = 'Passwords are managed and protected.'; Type = 'Domain'; Codes = 'OldPassword PasswordNeverExpires PasswordNotRequired ReversiblePassword NoPreauth WeakEncryption PasswordSetting' }
            @{ Ref = 'A.5.18'; Review = $true; Text = 'Access is reviewed regularly and removed when people leave.'; Type = 'Leaver'; Codes = 'Disabled Expired Stale NeverSignedIn LeaverActive LeaverSignedIn LeaverLate LeaverGroups Outlier' }
            @{ Ref = 'A.8.2'; Text = 'Admin rights are limited and controlled.'; Type = 'Admin'; Codes = 'Privileged AdminGroup DirectRight EverydayAdmin UnconstrainedDelegation ProtocolTransition' }
            @{ Ref = 'A.8.9'; Text = 'Security settings are defined and checked.'; Type = 'Domain'; Codes = 'DomainSetting' }
        )
    }
    PCIDSS = @{
        Name = 'PCI DSS 4.0.1'; StaleDays = 90; FreshDays = 182; Note = 'User access is reviewed at least every six months, and accounts unused for 90 days are removed or disabled.'
        Controls = @(
            @{ Ref = '7.2.2'; Text = 'People get only the access their job needs.'; Type = 'Privilege'; Codes = 'Privileged AdminGroup EverydayAdmin DirectRight Outlier ToxicPair BroadAccess' }
            @{ Ref = '7.2.4'; Review = $true; Text = 'User access is reviewed at least every six months.'; Type = 'Group'; Codes = 'NotReadable External NoManager NoGroupOwner EmptyGroup NoDescription' }
            @{ Ref = '7.2.5'; Text = 'System and application accounts have the least access they need.'; Type = 'Service'; Codes = 'NoOwner ServiceAccount UnconstrainedDelegation ProtocolTransition' }
            @{ Ref = '8.2.5'; Text = 'Access ends right away when someone leaves.'; Type = 'Leaver'; Codes = 'LeaverActive LeaverSignedIn LeaverLate LeaverGroups Disabled Expired' }
            @{ Ref = '8.2.6'; Text = 'Accounts unused for 90 days are removed or disabled.'; Type = 'Inactive'; Codes = 'Stale NeverSignedIn' }
            @{ Ref = '8.3'; Text = 'Passwords are strong and protected.'; Type = 'Domain'; Codes = 'PasswordNotRequired ReversiblePassword NoPreauth WeakEncryption PasswordSetting' }
            @{ Ref = '8.6.3'; Text = 'Service account passwords are changed and protected.'; Type = 'Service'; Codes = 'OldPassword PasswordNeverExpires' }
            @{ Ref = '2.2'; Text = 'Systems are configured securely.'; Type = 'Domain'; Codes = 'DomainSetting' }
        )
    }
    SOX = @{
        Name = 'SOX access controls'; StaleDays = 90; FreshDays = 92; Note = 'SOX does not number these controls. Use the names your company and auditor use.'
        Controls = @(
            @{ Ref = 'Access removal'; Text = 'Leavers lose access on time.'; Type = 'Leaver'; Codes = 'LeaverActive LeaverSignedIn LeaverLate LeaverGroups Disabled Expired' }
            @{ Ref = 'Access review'; Review = $true; Text = 'Access to financial systems is reviewed and signed off.'; Type = 'Group'; Codes = 'NotReadable External BroadAccess Stale NeverSignedIn Outlier NoManager NoGroupOwner EmptyGroup NoDescription' }
            @{ Ref = 'Privileged access'; Text = 'Admin rights are limited to people who need them.'; Type = 'Admin'; Codes = 'Privileged AdminGroup EverydayAdmin DirectRight UnconstrainedDelegation ProtocolTransition NoOwner ServiceAccount' }
            @{ Ref = 'Separation of duties'; Pairs = $true; Text = 'Nobody can both start and approve a transaction.'; Type = 'Privilege'; Codes = 'ToxicPair' }
            @{ Ref = 'Authentication'; Text = 'Password and sign-in settings meet policy.'; Type = 'Domain'; Codes = 'PasswordSetting DomainSetting OldPassword PasswordNeverExpires PasswordNotRequired ReversiblePassword NoPreauth WeakEncryption' }
        )
    }
    CIS = @{
        Name = 'CIS Controls 8.1'; StaleDays = 45; FreshDays = 92; Note = 'Accounts unused for 45 days are disabled, and accounts are checked every quarter.'
        Controls = @(
            @{ Ref = '4.1'; Text = 'Secure settings are kept for systems.'; Type = 'Domain'; Codes = 'DomainSetting PasswordSetting NoPreauth WeakEncryption ReversiblePassword' }
            @{ Ref = '5.1'; Text = 'There is a full list of accounts, checked every quarter.'; Type = 'Group'; Codes = 'NoManager NotReadable External' }
            @{ Ref = '5.2'; Text = 'Accounts use unique passwords.'; Type = 'Service'; Codes = 'OldPassword PasswordNeverExpires PasswordNotRequired' }
            @{ Ref = '5.3'; Text = 'Accounts unused for 45 days are disabled.'; Type = 'Inactive'; Codes = 'Stale NeverSignedIn' }
            @{ Ref = '5.4'; Text = 'Admins use a separate account for admin work.'; Type = 'Privilege'; Codes = 'EverydayAdmin Privileged AdminGroup DirectRight UnconstrainedDelegation ProtocolTransition' }
            @{ Ref = '5.5'; Text = 'There is a list of service accounts with owners.'; Type = 'Service'; Codes = 'NoOwner ServiceAccount' }
            @{ Ref = '6.2'; Text = 'Access is removed when people leave or change role.'; Type = 'Leaver'; Codes = 'LeaverActive LeaverSignedIn LeaverLate LeaverGroups Disabled Expired' }
            @{ Ref = '6.8'; Review = $true; Text = 'Access is based on role and reviewed every year.'; Type = 'Privilege'; Codes = 'Outlier ToxicPair BroadAccess NoGroupOwner EmptyGroup NoDescription' }
        )
    }
}

function Add-FlagControl {
    # Notes on each finding which control it belongs to.
    param($Rows, [string]$Framework)
    if (-not $Framework) { return }
    $map = @{}
    foreach ($control in $script:Frameworks[$Framework].Controls) { foreach ($code in $control.Codes -split ' ') { $map[$code] = "$($map[$code]) $($control.Ref)".Trim() } }
    if ($Framework -eq 'SOX') { foreach ($control in $script:Frameworks.SOX.Controls) { foreach ($code in $control.Codes -split ' ') { $map[$code] = $control.Ref } } }
    foreach ($row in $Rows) { foreach ($flag in $row.Flags) { $flag.Control = [string]$map[$flag.Code] } }
}
