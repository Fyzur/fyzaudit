# Everything that reads Active Directory. Nothing in this file writes; that is Changes.ps1.

$script:AccountProperties = @(
    'sAMAccountName', 'displayName', 'employeeID', 'mail', 'title', 'department', 'manager',
    'userAccountControl', 'lastLogonTimestamp', 'pwdLastSet', 'accountExpires', 'whenCreated',
    'servicePrincipalName', 'objectSid', 'description', 'managedBy', 'primaryGroupID',
    'msDS-SupportedEncryptionTypes', 'msDS-AllowedToDelegateTo'
)

# Properties a review can include or leave out. Group, name, account and AD location are always kept.
$script:ReviewProperties = @(
    [PSCustomObject]@{ Id = 'EmployeeID'; Label = 'Employee ID' }
    [PSCustomObject]@{ Id = 'Title'; Label = 'Job title' }
    [PSCustomObject]@{ Id = 'Department'; Label = 'Department' }
    [PSCustomObject]@{ Id = 'Manager'; Label = 'Manager' }
    [PSCustomObject]@{ Id = 'Email'; Label = 'Email' }
    [PSCustomObject]@{ Id = 'LastLogon'; Label = 'Last sign-in' }
    [PSCustomObject]@{ Id = 'PasswordSet'; Label = 'Password last set' }
    [PSCustomObject]@{ Id = 'Created'; Label = 'Account created' }
)

# Attributes that hold or unlock secrets. They never belong in a review file, even if the person running it can read them.
$script:SecretPattern = 'password|admpwd|unicodepwd|dbcspwd|pwdhistory|supplementalcredentials|msfve|keycredential|privatekey|trustauth'

function Assert-ExtraProperty {
    # Checks extra attribute names before a review starts, so a typo gives a clear message.
    param($Context, [string[]]$Name)
    foreach ($item in $Name) {
        if ($item -notmatch '^[A-Za-z][A-Za-z0-9-]{0,63}$') { throw "'$item' is not a valid AD attribute name." }
        if ($item -match $script:SecretPattern) { throw "'$item' can hold secrets, so it cannot be put in a review." }
        if ($Context.Demo) {
            if ($Context.Demo.Extra -notcontains $item) { throw "The demo company has no attribute called '$item'. Try company, telephoneNumber or extensionAttribute1." }
        }
        elseif (-not @(Get-ADObject -Server $Context.Server -SearchBase $Context.SchemaBase -LDAPFilter "(&(objectClass=attributeSchema)(lDAPDisplayName=$item))" -ErrorAction Stop).Count) {
            throw "Active Directory has no attribute called '$item'."
        }
    }
}

function ConvertTo-ExtraText {
    param([string]$Name, $Value)
    $parts = foreach ($item in @($Value)) {
        if ($null -eq $item) { continue }
        if ($item -is [byte]) { return '(binary data)' }
        if ($item -is [byte[]]) { '(binary data)' }
        elseif ($item -is [DateTime]) { Format-AuditDate $item -Time }
        elseif ($item -is [long] -and $Name -match 'Time(stamp)?$') { Format-AuditDate (ConvertFrom-FileTimeValue $item) -Time }
        else { [string]$item }
    }
    @($parts) -join '; '
}

function Find-DirectoryGroup {
    # Groups whose name or description contains the text, for the search box.
    param($Context, [string]$Text)
    $places = @(Get-SelectedContext $Context)
    if ($places.Count -gt 1) {
        return @(foreach ($place in $places) {
                $alone = @{} + $place
                $alone.Contexts = $null
                foreach ($hit in @(Find-DirectoryGroup -Context $alone -Text $Text)) { $hit.Description = (@($hit.Description, $place.Domain) | Where-Object { $_ }) -join ', '; $hit }
            })
    }
    if ($Context.Demo) {
        return @($Context.Demo.Objects.Values | Where-Object { $_.Class -eq 'group' -and ("$($_.Name) $($_.Description)").IndexOf($Text, [StringComparison]::OrdinalIgnoreCase) -ge 0 } |
                Sort-Object Name | Select-Object DN, Name, Description)
    }
    $value = ConvertTo-LdapValue $Text
    Get-ADGroup -Server $Context.Server -SearchBase $Context.SearchBase -LDAPFilter "(|(cn=*$value*)(sAMAccountName=*$value*)(description=*$value*))" -ResultSetSize 25 -Properties description -ErrorAction Stop |
        Sort-Object SamAccountName |
        ForEach-Object { [PSCustomObject]@{ DN = [string]$_.DistinguishedName; Name = [string]$_.SamAccountName; Description = [string]$_.Description } }
}

function Get-AuditContext {
    if (-not $script:Context) { $null = Connect-AuditDirectory }
    $script:Context
}

function Add-QueryRecord {
    param($Context, [string]$Purpose, [string]$Filter, [int]$Count)
    $Context.Queries.Add([PSCustomObject]@{ Purpose = $Purpose; Filter = $Filter; Returned = $Count })
}

function Get-ControlChangeDate {
    # When the account's settings, such as disabled, last changed. AD keeps this per attribute.
    param($Metadata)
    foreach ($item in @($Metadata)) {
        if ([string]$item -match '<pszAttributeName>userAccountControl</pszAttributeName>[\s\S]*?<ftimeLastOriginatingChange>([^<]+)<') {
            $when = [DateTime]::MinValue
            if ([DateTime]::TryParse($Matches[1], [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]'AdjustToUniversal, AssumeUniversal', [ref]$when)) { return $when }
        }
    }
    $null
}

function Test-HiddenAccount {
    # Every account has userAccountControl. When it comes back empty, AD is hiding it from this person, and a
    # missing value must never be read as "enabled, nothing wrong".
    param([string]$Class, $Control)
    $null -eq $Control -and ($Class -in 'user', 'computer', 'inetOrgPerson' -or $Class -like 'msDS-*ManagedServiceAccount')
}

function Test-LimitedToken {
    # True when the person is an administrator here, but Windows started this program without those rights.
    try {
        $me = [Security.Principal.WindowsIdentity]::GetCurrent()
        [bool]@($me.Claims | Where-Object { $_.Type -like '*/denyonlysid' -and $_.Value -eq 'S-1-5-32-544' }).Count
    }
    catch { $false }
}

function Get-HiddenAdvice {
    if (Test-LimitedToken) { return 'You are an administrator, but Windows started the tool without those rights. Close it, right-click Start-FyzAudit and choose Run as administrator.' }
    'Start the tool with an account that can read all account details, or ask an AD admin for read access.'
}

function Get-HiddenAccountCount {
    # Searches skip accounts whose details are hidden, without saying so. Counting them keeps an audit honest.
    param($Context, [string]$SearchBase, [int]$Limit)
    if (-not $SearchBase) { $SearchBase = $Context.SearchBase }
    if ($Context.Demo) { return @($Context.Demo.Objects.Values | Where-Object { $_.Hidden -and $_.DN.EndsWith($SearchBase, [StringComparison]::OrdinalIgnoreCase) }).Count }
    $size = @{ ResultPageSize = 500 }
    if ($Limit) { $size.ResultSetSize = $Limit }
    @(Get-ADObject -Server $Context.Server -SearchBase $SearchBase -LDAPFilter '(&(objectCategory=person)(objectClass=user))' -Properties userAccountControl @size -ErrorAction Stop | Where-Object { $null -eq $_.userAccountControl }).Count
}

function ConvertTo-AuditAccount {
    # Turns an AD object into a plain one, so the rest of the tool never depends on the AD module's types.
    param($InputObject, [string[]]$Extra)
    $extraValues = @{}
    $disabledOn = $null
    if (([int]$InputObject.userAccountControl) -band 2) { $disabledOn = Get-ControlChangeDate $InputObject.'msDS-ReplAttributeMetaData' }
    foreach ($name in @($Extra | Where-Object { $_ })) { $extraValues[$name] = ConvertTo-ExtraText -Name $name -Value $InputObject.$name }
    $sid = ''
    if ($InputObject.objectSid) { $sid = [string]$InputObject.objectSid }
    [PSCustomObject]@{
        DN          = [string]$InputObject.DistinguishedName
        Class       = [string]$InputObject.ObjectClass
        Name        = [string]$InputObject.Name
        Account     = [string]$InputObject.sAMAccountName
        DisplayName = [string]$InputObject.displayName
        EmployeeID  = [string]$InputObject.employeeID
        Email       = [string]$InputObject.mail
        Title       = [string]$InputObject.title
        Department  = [string]$InputObject.department
        ManagerDN   = [string]$InputObject.manager
        Control     = [int]$InputObject.userAccountControl
        Hidden      = Test-HiddenAccount -Class ([string]$InputObject.ObjectClass) -Control $InputObject.userAccountControl
        LastLogon   = ConvertFrom-FileTimeValue $InputObject.lastLogonTimestamp
        PasswordSet = ConvertFrom-FileTimeValue $InputObject.pwdLastSet
        Expires     = ConvertFrom-FileTimeValue $InputObject.accountExpires
        Created     = $InputObject.whenCreated
        Spns        = @($InputObject.servicePrincipalName | Where-Object { $_ } | ForEach-Object { [string]$_ })
        OwnerDN     = [string]$InputObject.managedBy
        Encryption  = [int]$InputObject.'msDS-SupportedEncryptionTypes'
        DelegatesTo = @($InputObject.'msDS-AllowedToDelegateTo' | Where-Object { $_ } | ForEach-Object { [string]$_ })
        Groups      = @($InputObject.memberOf | Where-Object { $_ } | ForEach-Object { [string]$_ })
        PrimaryGroupSid = $(if ($InputObject.primaryGroupID -and $sid) { ($sid -replace '-\d+$', '') + '-' + $InputObject.primaryGroupID } else { '' })
        Sid         = $sid
        DisabledOn  = $disabledOn
        Upn         = [string]$InputObject.userPrincipalName
        Description = [string]$InputObject.description
        Extra       = $extraValues
    }
}

function Get-DirectoryGroup {
    # Returns DN, Name, Sid, Description and the member list AD holds for a group.
    param($Context, [string]$Identity)
    $Context = Select-Context $Context $Identity
    if ($Context.Demo) {
        $group = Get-DemoGroup -Demo $Context.Demo -Identity $Identity
        $group.Name = Get-GroupLabel $Context $group.DN $group.Name
        return $group
    }
    $group = Get-ADGroup -Server $Context.Server -Identity $Identity -Properties member, description, managedBy -ErrorAction Stop
    [PSCustomObject]@{
        DN          = [string]$group.DistinguishedName
        Name        = Get-GroupLabel $Context ([string]$group.DistinguishedName) ([string]$group.SamAccountName)
        Sid         = [string]$group.SID
        Description = [string]$group.Description
        Owner       = Get-NameFromDN ([string]$group.ManagedBy)
        OwnerDN     = [string]$group.ManagedBy
        Members     = @($group.member | ForEach-Object { [string]$_ })
    }
}

function Get-DirectoryMember {
    # One query returns every direct member with its details, instead of one query per person.
    # primaryGroupID catches accounts AD leaves out of the member list, such as Domain Users.
    param($Context, $Group)
    $Context = Select-Context $Context $Group.DN
    $rid = ($Group.Sid -split '-')[-1]
    $filter = '(|(memberOf={0})(primaryGroupID={1}))' -f (ConvertTo-LdapValue $Group.DN), $rid
    if ($Context.Demo) { $found = @(Get-DemoMember -Demo $Context.Demo -Group $Group) }
    else {
        $found = @(Get-ADObject -Server $Context.Server -SearchBase $Context.SearchBase -LDAPFilter $filter -Properties @($script:AccountProperties + $Context.Extra | Where-Object { $_ } | Select-Object -Unique) -ErrorAction Stop |
                ForEach-Object { ConvertTo-AuditAccount $_ -Extra $Context.Extra })
    }
    Add-QueryRecord -Context $Context -Purpose "Direct members of $($Group.Name)" -Filter $filter -Count $found.Count
    $found
}

function Get-DirectoryUser {
    param($Context, [string]$Identity)
    if (Get-DnsFromDN $Identity) { $Context = Select-Context $Context $Identity }
    else {
        $places = @(Get-SelectedContext $Context)
        if ($places.Count -gt 1) { $Identity = (Get-DirectoryAccount -Context $Context -Identity $Identity).DN; $Context = Select-Context $Context $Identity }
    }
    if ($Context.Demo) { return Get-DemoUser -Demo $Context.Demo -Identity $Identity }
    $user = Get-ADUser -Server $Context.Server -Identity $Identity -Properties ($script:AccountProperties + @('LockedOut', 'LastBadPasswordAttempt', 'Office', 'whenChanged')) -ErrorAction Stop
    $account = ConvertTo-AuditAccount $user
    $account | Add-Member -NotePropertyMembers @{
        LockedOut       = [bool]$user.LockedOut
        LastBadPassword = $user.LastBadPasswordAttempt
        Office          = [string]$user.Office
        Changed         = $user.whenChanged
    }
    $account
}

function Get-DirectoryParentGroup {
    # Groups an object belongs to, in every connected domain. -Recurse asks the domain controller to follow nesting itself.
    param($Context, [string]$DN, [switch]$Recurse)
    $rule = ''
    if ($Recurse) { $rule = ':1.2.840.113556.1.4.1941:' }
    $filter = '(member{0}={1})' -f $rule, (ConvertTo-LdapValue $DN)
    $own = Select-Context $Context $DN -Quiet
    $places = @(@($own) + @(Get-SelectedContext $Context) | Where-Object { $_ })
    $seen = @{}
    foreach ($place in $places) {
        if ($seen.ContainsKey($place.SearchBase)) { continue }
        $seen[$place.SearchBase] = $true
        if ($place.Demo) { $found = @(Get-DemoParentGroup -Demo $place.Demo -DN $DN -Recurse:$Recurse) }
        else {
            $found = @(Get-ADGroup -Server $place.Server -SearchBase $place.SearchBase -LDAPFilter $filter -Properties description, managedBy -ErrorAction Stop |
                    ForEach-Object { [PSCustomObject]@{ DN = [string]$_.DistinguishedName; Name = [string]$_.SamAccountName; Description = [string]$_.Description; Owner = Get-NameFromDN ([string]$_.ManagedBy) } })
        }
        foreach ($group in $found) { $group.Name = Get-GroupLabel $Context $group.DN $group.Name; $group }
    }
}

function Find-DirectoryUser {
    # Accounts matching a name, for the search box. ANR is the lookup Outlook's address book uses.
    param($Context, [string]$Text)
    $places = @(Get-SelectedContext $Context)
    if ($places.Count -gt 1) {
        return @(foreach ($place in $places) {
                $alone = @{} + $place
                $alone.Contexts = $null
                foreach ($hit in @(Find-DirectoryUser -Context $alone -Text $Text)) { $hit.Description = (@($hit.Description, $place.Domain) | Where-Object { $_ }) -join ', '; $hit }
            })
    }
    if ($Context.Demo) {
        return @($Context.Demo.Objects.Values | Where-Object { $_.Class -in 'user', 'msDS-GroupManagedServiceAccount' -and ("$($_.Name) $($_.Account) $($_.Email) $($_.EmployeeID)").IndexOf($Text, [StringComparison]::OrdinalIgnoreCase) -ge 0 } |
                Sort-Object Name | ForEach-Object { [PSCustomObject]@{ DN = $_.DN; Name = $_.Name; Description = (@($_.Account, $_.Title, $_.Email) | Where-Object { $_ }) -join ', ' } })
    }
    # ANR does not look at the email attribute, the sign-in name or the employee ID, so those are asked for by name.
    $value = ConvertTo-LdapValue $Text
    $filter = "(&(|(anr=$value)(mail=$value*)(userPrincipalName=$value*)(employeeID=$value*))(|(&(objectCategory=person)(objectClass=user))(objectClass=msDS-GroupManagedServiceAccount)))"
    Get-ADObject -Server $Context.Server -SearchBase $Context.SearchBase -LDAPFilter $filter -ResultSetSize 25 -Properties sAMAccountName, displayName, title, mail -ErrorAction Stop | ForEach-Object {
        $name = [string]$_.displayName
        if (-not $name) { $name = [string]$_.Name }
        [PSCustomObject]@{ DN = [string]$_.DistinguishedName; Name = $name; Description = (@([string]$_.sAMAccountName, [string]$_.title, [string]$_.mail) | Where-Object { $_ }) -join ', ' }
    }
}

function Search-AccountByFilter {
    param($Context, [string]$Filter, [scriptblock]$DemoTest, [string[]]$More)
    if ($Context.Demo) { return @($Context.Demo.Objects.Values | Where-Object { $_.Class -notin 'group', 'foreignSecurityPrincipal' } | Where-Object $DemoTest) }
    @(Get-ADObject -Server $Context.Server -SearchBase $Context.SearchBase -LDAPFilter $Filter -Properties @($script:AccountProperties + $More + $Context.Extra | Where-Object { $_ } | Select-Object -Unique) -ErrorAction Stop |
            ForEach-Object { ConvertTo-AuditAccount $_ -Extra $Context.Extra })
}

function Get-DirectoryAccount {
    # One account of any kind, by DN, account name or UPN. A plain name is looked for in every connected domain.
    param($Context, [string]$Identity)
    $Identity = $Identity.Trim()
    $value = ConvertTo-LdapValue $Identity
    $filter = "(&(objectClass=user)(|(distinguishedName=$value)(sAMAccountName=$value)(sAMAccountName=$value`$)(userPrincipalName=$value)(mail=$value)(employeeID=$value)))"
    $test = { $_.DN -eq $Identity -or $_.Account -eq $Identity -or $_.Account -eq "$Identity`$" -or ($Identity -and ($_.Email -eq $Identity -or $_.EmployeeID -eq $Identity)) }.GetNewClosure()
    $places = @(Get-SelectedContext $Context)
    if (Get-DnsFromDN $Identity) { $places = @(Select-Context $Context $Identity) }
    $found = @(foreach ($place in $places) { Search-AccountByFilter -Context $place -Filter $filter -DemoTest $test })
    if (-not $found.Count) { throw "No account called '$Identity' was found in $(@($places | ForEach-Object { $_.Domain }) -join ', ')." }
    if ($found.Count -gt 1) { throw "'$Identity' matches more than one account. Search for it and pick the right one." }
    Add-QueryRecord -Context $Context -Purpose "Account $($found[0].Account)" -Filter $filter -Count 1
    $found[0]
}

function Get-DirectoryAccountSet {
    # Many accounts or groups by DN, 40 to a query, each from its own domain. Ones that cannot be reached are left out.
    param($Context, [string[]]$DN)
    foreach ($set in @($DN | Where-Object { $_ } | Group-Object { Get-DnsFromDN $_ })) {
        $place = Select-Context $Context $set.Group[0] -Quiet
        if (-not $place) { continue }
        $names = @($set.Group)
        if ($place.Demo) { $names | ForEach-Object { $place.Demo.Objects[$_] } | Where-Object { $_ }; continue }
        for ($start = 0; $start -lt $names.Count; $start += 40) {
            $parts = @($names[$start..([Math]::Min($start + 39, $names.Count - 1))] | ForEach-Object { "(distinguishedName=$(ConvertTo-LdapValue $_))" }) -join ''
            Get-ADObject -Server $place.Server -SearchBase $place.SearchBase -LDAPFilter "(|$parts)" -Properties @($script:AccountProperties + $place.Extra | Where-Object { $_ } | Select-Object -Unique) -ErrorAction Stop |
                ForEach-Object { ConvertTo-AuditAccount $_ -Extra $place.Extra }
        }
    }
}

function Search-DirectoryAccount {
    # Domain-wide searches. The demo uses the matching test instead of the filter.
    param($Context, [string]$Purpose, [string]$Filter, [scriptblock]$DemoTest, [string]$SearchBase)
    if (-not $SearchBase) { $SearchBase = $Context.SearchBase }
    if ($Context.Demo) {
        $found = @($Context.Demo.Objects.Values | Where-Object { $_.Class -notin 'group', 'foreignSecurityPrincipal' -and $_.DN.EndsWith($SearchBase, [StringComparison]::OrdinalIgnoreCase) } | Where-Object $DemoTest | Sort-Object Name)
    }
    else {
        $properties = @($script:AccountProperties + 'memberOf' + $Context.Extra | Where-Object { $_ } | Select-Object -Unique)
        $found = @(Get-ADObject -Server $Context.Server -SearchBase $SearchBase -LDAPFilter $Filter -ResultPageSize 500 -Properties $properties -ErrorAction Stop |
                ForEach-Object { ConvertTo-AuditAccount $_ -Extra $Context.Extra })
    }
    Add-QueryRecord -Context $Context -Purpose "$Purpose (in $SearchBase)" -Filter $Filter -Count $found.Count
    $found
}

function Search-DirectoryGroup {
    # Every group AD did not create itself, and whether it has members.
    param($Context, [string]$SearchBase)
    if (-not $SearchBase) { $SearchBase = $Context.SearchBase }
    $all = '(&(objectCategory=group)(!(isCriticalSystemObject=TRUE)))'
    $none = '(&(objectCategory=group)(!(isCriticalSystemObject=TRUE))(!(member=*)))'
    if ($Context.Demo) {
        $found = @($Context.Demo.Objects.Values | Where-Object { $_.Class -eq 'group' -and $_.Sid -notmatch '^S-1-5-32|-5\d\d$' -and $_.DN.EndsWith($SearchBase, [StringComparison]::OrdinalIgnoreCase) } | Sort-Object Name | ForEach-Object {
                [PSCustomObject]@{ DN = $_.DN; Name = $_.Name; Description = $_.Description; Owner = $_.Owner; Type = 'Security, global'; Created = $_.Created; Changed = $_.Created; Empty = ($_.Members.Count -eq 0) }
            })
    }
    else {
        $where = @{ Server = $Context.Server; SearchBase = $SearchBase; ResultPageSize = 500; ErrorAction = 'Stop' }
        $empty = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        Get-ADObject @where -LDAPFilter $none | ForEach-Object { $null = $empty.Add([string]$_.DistinguishedName) }
        $found = @(Get-ADObject @where -LDAPFilter $all -Properties sAMAccountName, description, managedBy, groupType, whenCreated, whenChanged | ForEach-Object {
                $type = [int]$_.groupType
                $scope = 'universal'
                if ($type -band 2) { $scope = 'global' } elseif ($type -band 4) { $scope = 'domain local' }
                $use = 'Distribution'
                if ($type -lt 0) { $use = 'Security' }
                [PSCustomObject]@{
                    DN = [string]$_.DistinguishedName; Name = [string]$_.sAMAccountName; Description = [string]$_.description; Owner = Get-NameFromDN ([string]$_.managedBy)
                    Type = "$use, $scope"; Created = $_.whenCreated; Changed = $_.whenChanged; Empty = $empty.Contains([string]$_.DistinguishedName)
                }
            })
        Add-QueryRecord -Context $Context -Purpose "Groups without members (in $SearchBase)" -Filter $none -Count $empty.Count
    }
    Add-QueryRecord -Context $Context -Purpose "Groups (in $SearchBase)" -Filter $all -Count $found.Count
    $found
}

$script:RightNames = @{
    FullControl = 'full control'; Replicate = 'copy every password in the domain (replication)'; ChangePermissions = 'change who has rights'
    EditAll = 'edit any setting'; ResetPassword = 'reset passwords'; EditMembers = 'change group members'
}

function Get-DirectoryRule {
    # Rights given out directly on the domain, its OUs and the admin template (AdminSDHolder), to anyone AD does not give them to by default.
    param($Context)
    if ($Context.Demo) { return @($Context.Demo.Rules | ForEach-Object { [PSCustomObject]$_ }) }
    $where = @{ Server = $Context.Server; Properties = 'nTSecurityDescriptor'; ErrorAction = 'Stop' }
    $filter = '(|(objectClass=organizationalUnit)(&(objectClass=container)(|(cn=Users)(cn=Computers)(cn=AdminSDHolder))))'
    $places = @(Get-ADObject @where -Identity $Context.SearchBase) + @(Get-ADObject @where -SearchBase $Context.SearchBase -LDAPFilter $filter -ResultPageSize 500)
    Add-QueryRecord -Context $Context -Purpose 'Permissions on the domain and its OUs' -Filter $filter -Count $places.Count
    $normal = '^S-1-5-(18|10|9|32-(544|548|550|554|557|561))$|^S-1-3-0$|-(498|512|516|517|518|519|521|526|527)$'
    foreach ($place in $places) {
        if (-not $place.nTSecurityDescriptor) { throw "The permissions on $($place.DistinguishedName) could not be read." }
        foreach ($rule in $place.nTSecurityDescriptor.GetAccessRules($true, $false, [Security.Principal.SecurityIdentifier])) {
            if ([string]$rule.AccessControlType -ne 'Allow' -or [string]$rule.IdentityReference -match $normal) { continue }
            $right = ConvertTo-RightName -Mask ([int]$rule.ActiveDirectoryRights) -ObjectType ([string]$rule.ObjectType) -AtRoot ([string]$place.DistinguishedName -eq $Context.SearchBase)
            if ($right) { [PSCustomObject]@{ Trustee = [string]$rule.IdentityReference; Right = $right; Where = [string]$place.DistinguishedName } }
        }
    }
}

function ConvertTo-RightName {
    # Names the rights that let someone take over accounts or groups. Everything else returns nothing.
    param([int]$Mask, [string]$ObjectType, [bool]$AtRoot)
    $any = $ObjectType -eq '00000000-0000-0000-0000-000000000000'
    if (($Mask -band 0xF01FF) -eq 0xF01FF) { return 'FullControl' }
    if ($Mask -band 0xC0000) { return 'ChangePermissions' }
    if ($Mask -band 0x100) {
        if ($AtRoot -and ($any -or $ObjectType -eq '1131f6ad-9c07-11d1-f79f-00c04fc2dcd2')) { return 'Replicate' }
        if ($any -or $ObjectType -eq '00299570-246d-11d0-a768-00aa006e0529') { return 'ResetPassword' }
    }
    if ($Mask -band 0x20) {
        if ($any) { return 'EditAll' }
        # The member attribute, or the set of attributes called Membership that holds it.
        if ($ObjectType -in 'bf9679c0-0de6-11d0-a285-00aa003049e2', 'bc0ac240-79a9-11d0-9020-00c04fc2d4cf') { return 'EditMembers' }
    }
}

function Get-DomainSetting {
    # The settings an auditor checks once per domain. Each part is read on its own, so one refusal does not hide the rest.
    param($Context)
    $value = @{}
    $problems = @{}
    if ($Context.Demo) { return @{ Value = $Context.Demo.Settings; Problems = $problems } }
    $at = @{ Server = $Context.Server; ErrorAction = 'Stop' }
    $read = {
        param($Name, $Code)
        try { & $Code } catch { $problems[$Name] = $_.Exception.Message }
    }
    & $read 'Password policy' {
        $policy = Get-ADDefaultDomainPasswordPolicy @at
        $value.MinLength = [int]$policy.MinPasswordLength; $value.Complexity = [bool]$policy.ComplexityEnabled; $value.Reversible = [bool]$policy.ReversibleEncryptionEnabled
        $value.Lockout = [int]$policy.LockoutThreshold; $value.MaxAge = [int]$policy.MaxPasswordAge.TotalDays; $value.History = [int]$policy.PasswordHistoryCount
    }
    & $read 'Extra password policies' {
        # AD hides this folder from ordinary users and returns nothing, which is not the same as having none.
        $value.FineGrainedHidden = -not @(Get-ADObject @at -SearchBase $Context.SearchBase -LDAPFilter '(objectClass=msDS-PasswordSettingsContainer)').Count
        $value.FineGrained = @(Get-ADFineGrainedPasswordPolicy @at -Filter * | ForEach-Object { "$($_.Name): $($_.MinPasswordLength) characters" })
    }
    & $read 'krbtgt password' {
        $set = ConvertFrom-FileTimeValue (Get-ADObject @at -SearchBase $Context.SearchBase -LDAPFilter '(sAMAccountName=krbtgt)' -Properties pwdLastSet).pwdLastSet
        $value.KrbtgtDays = [int]([DateTime]::UtcNow - $set).TotalDays
    }
    & $read 'Computers anyone can add' { $value.MachineQuota = [int](Get-ADObject @at -Identity $Context.SearchBase -Properties 'ms-DS-MachineAccountQuota').'ms-DS-MachineAccountQuota' }
    & $read 'Domain level' { $value.Level = [string](Get-ADDomain -Server $Context.Server -ErrorAction Stop).DomainMode }
    & $read 'Guest account' {
        $control = (Get-ADObject @at -SearchBase $Context.SearchBase -LDAPFilter "(objectSid=$($Context.DomainSid)-501)" -Properties userAccountControl).userAccountControl
        if ($null -eq $control) { throw 'AD hides from you whether this account is turned on.' }
        $value.Guest = -not ([int]$control -band 2)
    }
    & $read 'Recycle bin' { $value.RecycleBin = [bool]@((Get-ADOptionalFeature @at -Filter "Name -eq 'Recycle Bin Feature'").EnabledScopes).Count }
    & $read 'Trusts' { $value.Trusts = @(Get-ADTrust @at -Filter * | ForEach-Object { "$($_.Target), $($_.Direction)" }) }
    & $read 'Domain controllers' {
        $value.OldControllers = @(Get-ADObject @at -SearchBase $Context.SearchBase -LDAPFilter '(userAccountControl:1.2.840.113556.1.4.803:=8192)' -Properties operatingSystem | Where-Object { [string]$_.operatingSystem -match '200[038]|2012' } | ForEach-Object { "$($_.Name) ($($_.operatingSystem))" })
    }
    & $read 'Local admin passwords (LAPS)' {
        # Reads only when each password expires, never the password.
        $known = @('msLAPS-PasswordExpirationTime', 'ms-Mcs-AdmPwdExpirationTime' | Where-Object { @(Get-ADObject @at -SearchBase $Context.SchemaBase -LDAPFilter "(lDAPDisplayName=$_)").Count })
        $computers = '(objectCategory=computer)(!(userAccountControl:1.2.840.113556.1.4.803:=2))(!(userAccountControl:1.2.840.113556.1.4.803:=8192))'
        $all = @(Get-ADObject @at -SearchBase $Context.SearchBase -LDAPFilter "(&$computers)" -ResultPageSize 500).Count
        if (@(Get-ADObject @at -SearchBase $Context.SearchBase -LDAPFilter '(objectCategory=computer)' -Properties userAccountControl -ResultPageSize 500 | Where-Object { $null -eq $_.userAccountControl }).Count) { throw 'AD hides the details of some computers from you.' }
        $covered = 0
        if ($known.Count) { $covered = @(Get-ADObject @at -SearchBase $Context.SearchBase -LDAPFilter "(&$computers(|$(@($known | ForEach-Object { "($_=*)" }) -join '')))" -ResultPageSize 500).Count }
        $value.Laps = 100
        if ($all) { $value.Laps = [int][Math]::Floor(100 * $covered / $all) }
    }
    & $read 'Passwords in group policy' {
        $share = "\\$($Context.Domain)\SYSVOL\$($Context.Domain)\Policies"
        # Notes which file holds a password, never the password itself.
        $value.Gpp = @(Get-ChildItem -LiteralPath $share -Recurse -Include 'Groups.xml', 'Services.xml', 'ScheduledTasks.xml', 'DataSources.xml', 'Drives.xml', 'Printers.xml' -ErrorAction Stop |
                Where-Object { [IO.File]::ReadAllText($_.FullName) -match 'cpassword="[^"]+"' } | ForEach-Object { $_.FullName.Substring($share.Length + 1) })
    }
    @{ Value = $value; Problems = $problems }
}
