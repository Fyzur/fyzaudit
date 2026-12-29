# Works out who has access to a group, and through which nested groups.

$script:MaxPaths = 10

function Resolve-TrustedMember {
    # Someone from a trusted forest shows up as a placeholder named after their SID. If that domain is
    # connected, show who it really is, and keep the placeholder's DN because that is the actual member.
    param($Context, $Member)
    if ($Member.Class -ne 'foreignSecurityPrincipal' -or $Member.Name -notmatch '^(S-1-5-21-\d+-\d+-\d+)-\d+$' -or -not $Context.Known) { return $Member }
    $owner = @($Context.Known.Values | Where-Object { $_.DomainSid -eq $Matches[1] })[0]
    if (-not $owner) { return $Member }
    $sid = $Member.Name
    $real = @(Search-AccountByFilter -Context $owner -Filter "(objectSid=$sid)" -DemoTest { $_.Sid -eq $sid }.GetNewClosure())[0]
    if (-not $real) { return $Member }
    $copy = $real | Select-Object *
    $copy.DN = $Member.DN
    $copy
}

function Get-ExpandedGroup {
    # Reads one group and its direct members, and checks the two sources agree. Cached, so shared groups are read once.
    param($Context, [string]$Identity)
    if ($Context.Cache.ContainsKey($Identity)) { return $Context.Cache[$Identity] }

    $group = Get-DirectoryGroup -Context $Context -Identity $Identity
    if ($Context.Cache.ContainsKey($group.DN)) { return $Context.Cache[$group.DN] }

    $found = @(Get-DirectoryMember -Context $Context -Group $group)
    $listedSet = @{}
    foreach ($item in $found) { $listedSet[$item.DN] = $true }
    # Not in the search: members from another domain, and people whose memberOf is hidden from you. The group itself
    # still lists them, so read those one by one.
    $away = @($group.Members | Where-Object { -not $listedSet.ContainsKey($_) })
    if ($away.Count -and $Context.Shared) { $found += @(Get-DirectoryAccountSet -Context $Context -DN $away) }
    $found = @($found | ForEach-Object { Resolve-TrustedMember -Context $Context -Member $_ })
    $foundDNs = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($item in $found) { $null = $foundDNs.Add($item.DN) }
    $listed = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($dn in $group.Members) { $null = $listed.Add($dn) }

    $missing = @($group.Members | Where-Object { -not $foundDNs.Contains($_) })
    $extra = @($found | Where-Object { -not $listed.Contains($_.DN) })

    $expanded = [PSCustomObject]@{
        Group    = $group
        Members  = $found
        Missing  = $missing
        Listed   = $listed.Count
        Matched  = $found.Count - $extra.Count
        # Accounts here through their primary group. AD does not put these in the member list.
        Primary  = $extra.Count
    }
    $Context.Cache[$group.DN] = $expanded
    $expanded
}

function Resolve-GroupAccess {
    # Walks a group and everything nested in it. Safe with loops (A in B in A).
    param($Context, [string]$Identity)

    $root = Get-ExpandedGroup -Context $Context -Identity $Identity
    $rows = [ordered]@{}
    $nested = [ordered]@{}
    $checks = New-Object System.Collections.Generic.List[object]
    $opened = @{}
    $queued = @{}
    $loops = @{}
    $failed = @{}
    $queue = New-Object System.Collections.Generic.Queue[object]
    $queue.Enqueue(@{ DN = $root.Group.DN; Name = $root.Group.Name; Trail = @($root.Group.DN); Path = @($root.Group.Name) })

    while ($queue.Count) {
        $step = $queue.Dequeue()
        if ($failed.ContainsKey($step.DN)) { continue }
        $first = -not $opened.ContainsKey($step.DN)
        $opened[$step.DN] = $true

        try { $expanded = Get-ExpandedGroup -Context $Context -Identity $step.DN }
        catch {
            $failed[$step.DN] = $true
            $checks.Add([PSCustomObject]@{
                    ReviewedGroup = $root.Group.Name; Group = $step.Name; ListedInAD = $null; Returned = $null
                    ViaPrimaryGroup = $null; NotReadable = $null; Result = 'Failed'; Detail = $_.Exception.Message
                })
            continue
        }

        if ($first) {
            $result = 'Match'; $detail = ''
            if ($expanded.Missing.Count) {
                $result = 'Incomplete'
                $detail = 'AD lists these members, but would not show them to you. They are in a domain that cannot be reached, or hidden by permissions.'
            }
            $checks.Add([PSCustomObject]@{
                    ReviewedGroup = $root.Group.Name; Group = $expanded.Group.Name; ListedInAD = $expanded.Listed; Returned = $expanded.Matched
                    ViaPrimaryGroup = $expanded.Primary; NotReadable = $expanded.Missing.Count; Result = $result; Detail = $detail
                })
        }

        $direct = ($step.Trail.Count -eq 1)
        $people = @($expanded.Members | Where-Object { $_.Class -ne 'group' })
        $people += @($expanded.Missing | ForEach-Object {
                [PSCustomObject]@{
                    DN = $_; Class = 'unresolved'; Name = Get-NameFromDN $_; Account = ''; DisplayName = ''; EmployeeID = ''; Email = ''; Title = ''
                    Department = ''; ManagerDN = ''; Control = 0; LastLogon = $null; PasswordSet = $null; Expires = $null; Created = $null
                    Spns = @(); OwnerDN = ''; Encryption = 0; DelegatesTo = @(); Groups = @(); PrimaryGroupSid = ''; DisabledOn = $null; Sid = ''; Description = ''; Extra = @{}
                }
            })
        foreach ($person in $people) {
            if (-not $rows.Contains($person.DN)) {
                $rows[$person.DN] = @{ Person = $person; Direct = $false; Nested = $false; Paths = New-Object System.Collections.Generic.List[string] }
            }
            $row = $rows[$person.DN]
            if ($direct) { $row.Direct = $true } else { $row.Nested = $true }
            if ($row.Paths.Count -lt $script:MaxPaths) { $row.Paths.Add($step.Path -join ' > ') }
        }

        foreach ($child in @($expanded.Members | Where-Object { $_.Class -eq 'group' })) {
            $name = $child.Account
            if (-not $name) { $name = $child.Name }
            $name = Get-GroupLabel $Context $child.DN $name
            if ($step.Trail -contains $child.DN) { $loops[$child.DN] = "$($step.Path -join ' > ') > $name"; continue }
            if (-not $nested.Contains($child.DN)) {
                $nested[$child.DN] = [PSCustomObject]@{ ReviewedGroup = $root.Group.Name; NestedGroup = $name; Path = ($step.Path + $name) -join ' > '; Description = $child.Description }
            }
            # Every group is opened at least once, so nobody is missed. The limit only stops endless duplicate paths.
            if ([int]$queued[$child.DN] -lt $script:MaxPaths) {
                $queued[$child.DN] = 1 + [int]$queued[$child.DN]
                $queue.Enqueue(@{ DN = $child.DN; Name = $name; Trail = $step.Trail + $child.DN; Path = $step.Path + $name })
            }
        }
    }

    [PSCustomObject]@{
        Group  = $root.Group
        Rows   = @($rows.Values)
        Nested = @($nested.Values)
        Checks = $checks.ToArray()
        Loops  = @($loops.Values)
        Opened = @($opened.Keys | Where-Object { -not $failed.ContainsKey($_) })
    }
}

function Get-PrivilegedTarget {
    # Enterprise Admins and Schema Admins exist only in the forest root domain, so not finding them elsewhere is normal.
    param([string]$DomainSid)
    @{ Name = 'Domain Admins'; Sid = "$DomainSid-512" }
    @{ Name = 'Enterprise Admins'; Sid = "$DomainSid-519"; Optional = $true }
    @{ Name = 'Schema Admins'; Sid = "$DomainSid-518"; Optional = $true }
    @{ Name = 'Administrators'; Sid = 'S-1-5-32-544' }
    @{ Name = 'Account Operators'; Sid = 'S-1-5-32-548' }
    @{ Name = 'Server Operators'; Sid = 'S-1-5-32-549' }
    @{ Name = 'Backup Operators'; Sid = 'S-1-5-32-551' }
}

function Resolve-UserAccess {
    # Every group an account is in, and the chain that puts it there. Walks upward, then checks the
    # result against the domain controller's own answer.
    param($Context, $Account)
    $found = [ordered]@{}
    $queued = @{}
    # Shared between accounts, so looking up a whole team reads each group once.
    $parents = $Context.Parents
    $queue = New-Object System.Collections.Generic.Queue[object]
    $push = {
        param($Group, $Chain, $Trail)
        if (-not $found.Contains($Group.DN)) { $found[$Group.DN] = @{ Group = $Group; Direct = $false; Nested = $false; Primary = $false; Paths = New-Object System.Collections.Generic.List[string] } }
        if ([int]$queued[$Group.DN] -ge $script:MaxPaths) { return }
        $queued[$Group.DN] = 1 + [int]$queued[$Group.DN]
        $names = @($Group.Name) + @($Chain)
        $entry = $found[$Group.DN]
        if ($names.Count -eq 1) { $entry.Direct = $true } else { $entry.Nested = $true }
        $entry.Paths.Add($names -join ' > ')
        $queue.Enqueue(@{ DN = $Group.DN; Chain = $names; Trail = @($Trail) + $Group.DN })
    }
    foreach ($group in @(Get-DirectoryParentGroup -Context $Context -DN $Account.DN)) { & $push $group @() @() }
    $primary = $null
    if ($Account.PrimaryGroupSid) {
        $primary = Get-DirectoryGroup -Context $Context -Identity $Account.PrimaryGroupSid
        & $push $primary @() @()
        $found[$primary.DN].Primary = $true
    }
    while ($queue.Count) {
        $step = $queue.Dequeue()
        if (-not $parents.ContainsKey($step.DN)) { $parents[$step.DN] = @(Get-DirectoryParentGroup -Context $Context -DN $step.DN) }
        foreach ($group in $parents[$step.DN]) { if ($step.Trail -notcontains $group.DN) { & $push $group $step.Chain $step.Trail } }
    }
    $listed = @{}
    $starts = @($Account.DN)
    if ($primary) { $starts += $primary.DN; $listed[$primary.DN] = $true }
    foreach ($start in $starts) { foreach ($group in @(Get-DirectoryParentGroup -Context $Context -DN $start -Recurse)) { $listed[$group.DN] = $true } }
    $missing = @($listed.Keys | Where-Object { -not $found.Contains($_) })
    Add-QueryRecord -Context $Context -Purpose "Groups of $($Account.Account), nested ones included" -Filter "(member:1.2.840.113556.1.4.1941:=$(ConvertTo-LdapValue $Account.DN))" -Count $listed.Count
    $result = 'Match'; $detail = ''
    if ($missing.Count) { $result = 'Incomplete'; $detail = 'The domain controller reports groups that could not be read one by one.' }
    [PSCustomObject]@{
        Entries = @($found.Values)
        Check   = [PSCustomObject]@{
            ReviewedGroup = $Account.Account; Group = $Account.Account; ListedInAD = $listed.Count; Returned = $found.Count
            ViaPrimaryGroup = [int][bool]$primary; NotReadable = $missing.Count; Result = $result; Detail = $detail
        }
    }
}

function Get-PrivilegedMap {
    # Every account in the built-in admin groups, nested members included. DN -> group names.
    param($Context, [string]$DomainSid)
    $map = @{}
    $accounts = @{}
    $warnings = New-Object System.Collections.Generic.List[string]
    $groupDNs = @{}
    $targets = @(Get-PrivilegedTarget -DomainSid $DomainSid)
    foreach ($target in $targets) {
        try { $access = Resolve-GroupAccess -Context $Context -Identity $target.Sid }
        catch {
            if (-not $target.Optional) { $warnings.Add("Could not read $($target.Name), so privileged accounts may be missing their flag: $($_.Exception.Message)") }
            continue
        }
        $groupDNs[$access.Group.DN] = $true
        foreach ($check in $access.Checks) {
            if ($check.Result -eq 'Failed') { $warnings.Add("Could not read $($check.Group) inside $($target.Name), so privileged accounts may be missing their flag.") }
        }
        foreach ($row in $access.Rows) {
            if (-not $map.ContainsKey($row.Person.DN)) { $map[$row.Person.DN] = New-Object System.Collections.Generic.List[string] }
            $map[$row.Person.DN].Add($access.Group.Name)
            $accounts[$row.Person.DN] = $row.Person
        }
    }
    [PSCustomObject]@{ Map = $map; Accounts = $accounts; Groups = $groupDNs; Warnings = $warnings.ToArray() }
}
