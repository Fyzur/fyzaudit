# One collector per audit type. Each returns the same shape, so the report and exports work for all of them.

function New-Collection {
    @{
        Rows = New-Object System.Collections.Generic.List[object]; Groups = New-Object System.Collections.Generic.List[object]
        Nested = New-Object System.Collections.Generic.List[object]; Checks = New-Object System.Collections.Generic.List[object]
        Members = New-Object System.Collections.Generic.List[object]; Warnings = New-Object System.Collections.Generic.List[string]
    }
}

function New-CheckRecord {
    param([string]$Name, $Listed, $Returned, [string]$Result = 'Match', [string]$Detail = '')
    [PSCustomObject]@{ ReviewedGroup = $Name; Group = $Name; ListedInAD = $Listed; Returned = $Returned; ViaPrimaryGroup = $null; NotReadable = $null; Result = $Result; Detail = $Detail }
}

function Add-MembershipEdge {
    # Who sits directly in which group. This is what a cleanup or an access review works on.
    param($Context, $All, $Edges, $Access, $ByDN)
    foreach ($groupDN in $Access.Opened) {
        $expanded = $Context.Cache[$groupDN]
        $listed = @{}
        foreach ($dn in $expanded.Group.Members) { $listed[$dn] = $true }
        foreach ($member in $expanded.Members) {
            if (-not $listed.ContainsKey($member.DN)) { continue }
            # One membership can feed several audited groups. List it once and name them all.
            $key = "$groupDN|$($member.DN)"
            if ($Edges.ContainsKey($key)) { if (($Edges[$key].Audited -split ', ') -notcontains $Access.Group.Name) { $Edges[$key].Audited += ", $($Access.Group.Name)" }; continue }
            $row = $ByDN[$member.DN]
            $level = 'OK'; $why = ''; $kind = 'Group'; $label = $member.Name; $manager = $member.OwnerDN
            if ($row) { $level = $row.Level; $why = @($row.Flags | ForEach-Object { $_.Reason }) -join ' '; $kind = $row.Kind; $label = $row.Name; $manager = $row.ManagerDN }
            $Edges[$key] = [PSCustomObject]@{ Name = $label; Account = $member.Account; Kind = $kind; Level = $level; Why = $why; DN = $member.DN; Group = $expanded.Group.Name; GroupDN = $groupDN; Audited = $Access.Group.Name; ManagerDN = [string]$manager; OwnerDN = [string]$expanded.Group.OwnerDN }
            $All.Members.Add($Edges[$key])
        }
        # Members that could not be read still have the access, so a reviewer has to see them.
        foreach ($dn in $expanded.Missing) {
            $key = "$groupDN|$dn"
            if ($Edges.ContainsKey($key)) { continue }
            $Edges[$key] = [PSCustomObject]@{ Name = Get-NameFromDN $dn; Account = ''; Kind = 'Unreadable'; Level = 'High'; Why = 'AD lists this member but its details could not be read.'; DN = $dn; Group = $expanded.Group.Name; GroupDN = $groupDN; Audited = $Access.Group.Name; ManagerDN = ''; OwnerDN = [string]$expanded.Group.OwnerDN }
            $All.Members.Add($Edges[$key])
        }
    }
}

function Get-GroupCollection {
    param($Context, $Setting, [string[]]$Name, $Privileged, [string[]]$SkipFlag, [string[]]$Optional)
    $all = New-Collection
    $done = @{}
    $edges = @{}
    $position = 0
    foreach ($item in $Name) {
        Write-Progress -Activity 'Audit' -Status $item -PercentComplete (100 * $position / $Name.Count)
        $position++
        try { $access = Resolve-GroupAccess -Context $Context -Identity $item }
        catch {
            if ($Optional -contains $item) { continue }
            # A group that cannot be read stays in the package as a failure. It is never skipped quietly.
            $all.Groups.Add([PSCustomObject]@{ Name = $item; Description = ''; Owner = ''; People = 0; Direct = 0; Nested = 0; High = 0; Review = 0; Result = 'Failed'; Detail = $_.Exception.Message })
            $all.Checks.Add((New-CheckRecord -Name $item -Result 'Failed' -Detail $_.Exception.Message))
            continue
        }
        if ($done.ContainsKey($access.Group.DN)) { continue }
        $done[$access.Group.DN] = $true
        $rows = @($access.Rows | ForEach-Object {
                ConvertTo-AccessRow -Access $access -Row $_ -PrivilegedMap $Privileged.Map -StaleDays $Setting.StaleDays -PasswordDays $Setting.PasswordDays -Now $Setting.Now -ServicePattern $Setting.ServicePattern -SkipFlag $SkipFlag
            } | Sort-Object @{ e = { @('High', 'Review', 'Info', 'OK').IndexOf($_.Level) } }, Name)
        $byDN = @{}
        foreach ($row in $rows) { $all.Rows.Add($row); $byDN[$row.DN] = $row }
        foreach ($nested in $access.Nested) { $all.Nested.Add($nested) }
        foreach ($check in $access.Checks) { $all.Checks.Add($check) }
        foreach ($loop in $access.Loops) { $all.Warnings.Add("Groups are nested in a loop: $loop. Nobody was missed, but the nesting should be fixed.") }

        Add-MembershipEdge -Context $Context -All $all -Edges $edges -Access $access -ByDN $byDN
        $result = 'Match'
        if (@($access.Checks | Where-Object { $_.Result -ne 'Match' }).Count) { $result = 'Incomplete' }
        $all.Groups.Add([PSCustomObject]@{
                Name = $access.Group.Name; Description = $access.Group.Description; Owner = $access.Group.Owner; People = $rows.Count
                Direct = @($rows | Where-Object { $_.Access -ne 'Nested' }).Count; Nested = @($rows | Where-Object { $_.Access -eq 'Nested' }).Count
                High = @($rows | Where-Object { $_.Level -eq 'High' }).Count; Review = @($rows | Where-Object { $_.Level -eq 'Review' }).Count; Result = $result; Detail = ''
            })
    }
    $all
}

function Get-UserCollection {
    param($Context, $Setting, [string[]]$Name, $Privileged)
    $all = New-Collection
    $seen = @{}
    $position = 0
    foreach ($item in $Name) {
        Write-Progress -Activity 'Audit' -Status $item -PercentComplete (100 * $position / $Name.Count)
        $position++
        try {
            $account = Get-DirectoryAccount -Context $Context -Identity $item
            $access = Resolve-UserAccess -Context $Context -Account $account
        }
        catch { $all.Checks.Add((New-CheckRecord -Name $item -Result 'Failed' -Detail $_.Exception.Message)); continue }
        if ($seen.ContainsKey($account.DN)) { continue }
        $seen[$account.DN] = $true
        $all.Checks.Add($access.Check)
        $adminThrough = @()
        if ($Privileged.Map.ContainsKey($account.DN)) { $adminThrough = @($Privileged.Map[$account.DN] | Select-Object -Unique) }
        foreach ($entry in $access.Entries) {
            $row = ConvertTo-AuditRow -Person $account -PrivilegedGroups $adminThrough -StaleDays $Setting.StaleDays -PasswordDays $Setting.PasswordDays -Now $Setting.Now -ServicePattern $Setting.ServicePattern -SkipFlag 'Privileged'
            $row.GroupCount = $access.Entries.Count
            $row.Group = $entry.Group.Name
            $row.Paths = @($entry.Paths.ToArray())
            $row.Access = 'Direct'
            if ($entry.Nested) { $row.Access = 'Nested' }
            if ($entry.Nested -and $entry.Direct) { $row.Access = 'Direct and nested' }
            if ($entry.Primary) { $row.Access = 'Primary group' }
            $isAdmin = $Privileged.Groups.ContainsKey($entry.Group.DN)
            if ($isAdmin) {
                $row.Flags = @(New-AuditFlag 'AdminGroup' 'High' "$($entry.Group.Name) gives admin rights.") + @($row.Flags)
                $row.Level = 'High'
            }
            $all.Rows.Add($row)
            $all.Groups.Add([PSCustomObject]@{ Name = $entry.Group.Name; Description = $entry.Group.Description; Owner = [string]$entry.Group.Owner; Member = $row.Name; Access = $row.Access; Admin = $isAdmin; Result = 'Match'; Detail = '' })
            if ($entry.Direct -and -not $entry.Primary) {
                $all.Members.Add([PSCustomObject]@{ Name = $row.Name; Account = $row.Account; Kind = $row.Kind; Level = $row.Level; Why = $(if ($isAdmin) { 'Gives admin rights.' } else { $entry.Group.Description }); DN = $account.DN; Group = $entry.Group.Name; GroupDN = $entry.Group.DN; Audited = $row.Name; ManagerDN = $row.ManagerDN; OwnerDN = '' })
            }
        }
    }
    $all
}

function Get-AccountCollection {
    # Service, inactive and disabled account audits: one search across the domain or an OU.
    param($Context, $Setting, [string]$Type, [string]$SearchBase, [string[]]$ServicePrefix, [bool]$NeverExpires, [string]$Include, $Privileged)
    $all = New-Collection
    $person = '(objectCategory=person)(objectClass=user)'
    $computer = '(objectCategory=computer)'
    $off = '(userAccountControl:1.2.840.113556.1.4.803:=2)'
    $pattern = $Setting.ServicePattern
    $limit = $Setting.Now.AddDays(-$Setting.StaleDays)
    switch ($Type) {
        'Service' {
            $label = 'Service accounts'
            $signs = '(servicePrincipalName=*)' + (@($ServicePrefix | Where-Object { $_ -and $_.Trim() } | ForEach-Object { "(sAMAccountName=$(ConvertTo-LdapValue $_.Trim())*)" }) -join '')
            if ($NeverExpires) { $signs += '(userAccountControl:1.2.840.113556.1.4.803:=65536)' }
            $filter = "(|(objectClass=msDS-GroupManagedServiceAccount)(objectClass=msDS-ManagedServiceAccount)(&$person(!(sAMAccountName=krbtgt*))(|$signs)))"
            $test = { $_.Class -like 'msDS-*' -or ($_.Class -eq 'user' -and ($_.Spns.Count -or ($pattern -and $_.Account -match $pattern) -or ($NeverExpires -and $_.Control -band 0x10000))) }.GetNewClosure()
        }
        'Inactive' {
            $label = 'Inactive accounts'
            $what = @{ Users = "(&$person)"; Computers = $computer; Both = "(|(&$person)$computer)" }[$Include]
            $filter = "(&$what(!$off)(whenCreated<=$($limit.ToString('yyyyMMddHHmmss')).0Z)(|(lastLogonTimestamp<=$($limit.ToFileTimeUtc()))(!(lastLogonTimestamp=*))))"
            $classes = @{ Users = @('user'); Computers = @('computer'); Both = @('user', 'computer') }[$Include]
            $test = { $classes -contains $_.Class -and -not ($_.Control -band 2) -and $_.Created -le $limit -and (-not $_.LastLogon -or $_.LastLogon -le $limit) }.GetNewClosure()
        }
        'Disabled' {
            $label = 'Disabled accounts with access'
            # Guest and krbtgt are always disabled and always in a group. That is how AD is made, not a finding.
            $filter = "(&$person$off(memberOf=*)(!(isCriticalSystemObject=TRUE)))"
            $test = { $_.Class -eq 'user' -and $_.Control -band 2 -and $_.Groups.Count }
        }
    }
    Write-Progress -Activity 'Audit' -Status "Searching for $($label.ToLowerInvariant())" -PercentComplete 40
    $found = @(Search-DirectoryAccount -Context $Context -Purpose $label -Filter $filter -DemoTest $test -SearchBase $SearchBase)
    Write-Progress -Activity 'Audit' -Status "Checking $($found.Count) accounts" -PercentComplete 75
    foreach ($account in $found) {
        $adminThrough = @()
        if ($Privileged.Map.ContainsKey($account.DN)) { $adminThrough = @($Privileged.Map[$account.DN] | Select-Object -Unique) }
        $row = ConvertTo-AuditRow -Person $account -PrivilegedGroups $adminThrough -StaleDays $Setting.StaleDays -PasswordDays $Setting.PasswordDays -Now $Setting.Now -ServicePattern $pattern
        $all.Rows.Add($row)
        $all.Members.Add([PSCustomObject]@{ Name = $row.Name; Account = $row.Account; Kind = $row.Kind; Level = $row.Level; Why = @($row.Flags | ForEach-Object { $_.Reason }) -join ' '; DN = $row.DN; Group = ''; GroupDN = ''; Audited = $label; GroupCount = $row.GroupCount; ManagerDN = $row.ManagerDN; OwnerDN = '' })
    }
    $all.Checks.Add((New-CheckRecord -Name $label -Returned $found.Count))
    $all
}

function Get-GroupHealthCollection {
    param($Context, [string]$SearchBase)
    $all = New-Collection
    Write-Progress -Activity 'Audit' -Status 'Reading groups' -PercentComplete 40
    $found = @(Search-DirectoryGroup -Context $Context -SearchBase $SearchBase)
    foreach ($group in $found) {
        $flags = @(
            if ($group.Empty) { New-AuditFlag 'EmptyGroup' 'Review' 'The group has no members.' }
            if (-not $group.Owner) { New-AuditFlag 'NoGroupOwner' 'Review' 'Nobody is recorded as the owner.' }
            if (-not $group.Description) { New-AuditFlag 'NoDescription' 'Info' 'There is no description, so its purpose is unclear.' }
        )
        $members = 'Has members'
        if ($group.Empty) { $members = 'Empty' }
        $all.Rows.Add([PSCustomObject][ordered]@{
                Group = ''; Name = $group.Name; Account = ''; EmployeeID = ''; Kind = 'Group'; Status = $members; Access = $group.Type; Paths = @(); Level = Get-HighestLevel $flags; Flags = $flags
                Services = ''; AdminThrough = ''; GroupCount = 0; Title = ''; Department = ''; Manager = $group.Owner; Email = ''; LastLogon = ''; PasswordSet = ''
                Created = Format-AuditDate $group.Created; LeftOn = ''; DisabledOn = ''; Description = $group.Description; Domain = Get-DnsFromDN $group.DN; DN = $group.DN; ManagerDN = ''; Extra = @{}
            })
    }
    $all.Checks.Add((New-CheckRecord -Name 'Groups' -Returned $found.Count))
    $all
}

function New-AccountMember {
    param($Row, [string]$Label)
    [PSCustomObject]@{ Name = $Row.Name; Account = $Row.Account; Kind = $Row.Kind; Level = $Row.Level; Why = @($Row.Flags | ForEach-Object { $_.Reason }) -join ' '; DN = $Row.DN; Group = ''; GroupDN = ''; Audited = $Label; GroupCount = $Row.GroupCount; ManagerDN = $Row.ManagerDN; OwnerDN = '' }
}

function Get-LeaverCollection {
    # Compares HR's list of leavers with AD. Each entry is @{ Id; Name; Left }.
    param($Context, $Setting, $Leavers, [int]$GraceDays, $Privileged)
    $all = New-Collection
    $byKey = @{}
    $ids = @($Leavers | ForEach-Object { $_.Id } | Select-Object -Unique)
    foreach ($place in @(Get-SelectedContext $Context)) {
        for ($start = 0; $start -lt $ids.Count; $start += 40) {
            Write-Progress -Activity 'Audit' -Status "Looking for leavers in $($place.Domain)" -PercentComplete (80 * $start / $ids.Count)
            $batch = @($ids[$start..([Math]::Min($start + 39, $ids.Count - 1))])
            $parts = @($batch | ForEach-Object { $value = ConvertTo-LdapValue $_; "(employeeID=$value)(sAMAccountName=$value)(mail=$value)(userPrincipalName=$value)" }) -join ''
            $found = @(Search-AccountByFilter -Context $place -More 'memberOf', 'msDS-ReplAttributeMetaData', 'userPrincipalName' -Filter "(&(objectCategory=person)(objectClass=user)(|$parts))" -DemoTest { $batch -contains $_.EmployeeID -or $batch -contains $_.Account -or $batch -contains $_.Email }.GetNewClosure())
            foreach ($account in $found) {
                foreach ($key in @(@($account.EmployeeID, $account.Account, $account.Email, $account.Upn) | Where-Object { $_ } | Select-Object -Unique)) {
                    if (-not $byKey.ContainsKey($key)) { $byKey[$key] = New-Object System.Collections.Generic.List[object] }
                    $byKey[$key].Add($account)
                }
            }
        }
        Add-QueryRecord -Context $Context -Purpose "Leavers in $($place.Domain)" -Filter '(|(employeeID=...)(sAMAccountName=...)(mail=...)(userPrincipalName=...))' -Count $byKey.Count
    }
    $seen = @{}
    $undated = 0
    foreach ($leaver in $Leavers) {
        $accounts = @()
        if ($byKey.ContainsKey($leaver.Id)) { $accounts = @($byKey[$leaver.Id]) }
        if (-not $accounts.Count) {
            $all.Rows.Add([PSCustomObject][ordered]@{
                    Group = ''; Name = $(if ($leaver.Name) { $leaver.Name } else { $leaver.Id }); Account = ''; EmployeeID = $leaver.Id; Kind = 'Not in AD'; Status = $(if ($Setting.Hidden) { 'Unknown' } else { 'No account' }); Access = ''; Paths = @(); Level = 'OK'; Flags = @()
                    Services = ''; AdminThrough = ''; GroupCount = 0; Title = ''; Department = ''; Manager = ''; Email = ''; LeftOn = Format-AuditDate $leaver.Left; DisabledOn = ''; LastLogon = ''; PasswordSet = ''; Created = ''
                    Description = $(if ($Setting.Hidden) { 'No match found, but AD hides some details from you, so an account may exist.' } else { 'No AD account matches this ID.' }); Domain = ''; DN = "HR:$($leaver.Id)"; ManagerDN = ''; Extra = @{}
                })
            continue
        }
        foreach ($account in $accounts) {
            if ($seen.ContainsKey($account.DN)) { continue }
            $seen[$account.DN] = $true
            $adminThrough = @()
            if ($Privileged.Map.ContainsKey($account.DN)) { $adminThrough = @($Privileged.Map[$account.DN] | Select-Object -Unique) }
            $row = ConvertTo-AuditRow -Person $account -PrivilegedGroups $adminThrough -StaleDays $Setting.StaleDays -PasswordDays $Setting.PasswordDays -Now $Setting.Now -ServicePattern $Setting.ServicePattern
            $flags = New-Object System.Collections.Generic.List[object]
            $gone = $leaver.Left -and $leaver.Left -le $Setting.Now
            $row.LeftOn = Format-AuditDate $leaver.Left
            if ($account.Hidden) { foreach ($flag in $row.Flags) { $flags.Add($flag) } }
            elseif ($gone -or -not $leaver.Left) {
                $days = 0
                if ($leaver.Left) { $days = [int][Math]::Floor(($Setting.Now - $leaver.Left).TotalDays) }
                if (-not ($account.Control -band 2)) {
                    if (-not $leaver.Left -or $days -gt $GraceDays) { $flags.Add((New-AuditFlag 'LeaverActive' 'High' $(if ($leaver.Left) { "Left $days days ago, but the account is still active." } else { 'On the leaver list, but the account is still active.' }))) }
                }
                elseif ($leaver.Left -and $account.DisabledOn) {
                    $late = [int][Math]::Floor(($account.DisabledOn - $leaver.Left).TotalDays)
                    if ($late -gt $GraceDays) { $flags.Add((New-AuditFlag 'LeaverLate' 'Review' "Disabled about $late days after leaving.")) }
                }
                elseif ($leaver.Left) { $undated++ }
                # The last sign-in time can be two weeks behind, never ahead, so a later date is real.
                if ($leaver.Left -and $account.LastLogon -and $account.LastLogon -gt $leaver.Left.AddDays(1)) { $flags.Add((New-AuditFlag 'LeaverSignedIn' 'High' "The account signed in on $(Format-AuditDate $account.LastLogon), after the person left.")) }
                if (@($account.Groups).Count) { $flags.Add((New-AuditFlag 'LeaverGroups' 'Review' "Still in $(@($account.Groups).Count) group$(if (@($account.Groups).Count -ne 1) { 's' }).")) }
                if ($adminThrough.Count) { $flags.Add((New-AuditFlag 'Privileged' 'High' "Has admin rights through $($adminThrough -join ', ').")) }
            }
            $row.Flags = $flags.ToArray()
            $row.Level = Get-HighestLevel $row.Flags
            $all.Rows.Add($row)
            $all.Members.Add((New-AccountMember $row 'Leavers'))
        }
    }
    # Without this date a late disable cannot be seen, so say so and do not call the audit complete.
    if ($undated) { $all.Checks.Add((New-CheckRecord -Name 'Dates accounts were disabled' -Result 'Failed' -Detail "Your account cannot read when $undated of these accounts were disabled, so late ones may be missing. Run this with an account that can read replication details.")) }
    $all.Checks.Add((New-CheckRecord -Name 'Leaver list' -Listed $Leavers.Count -Returned $Leavers.Count))
    $all
}

function Get-PrivilegeCollection {
    # Least privilege: rights given out directly, everyday accounts with admin rights, unusual amounts of access, and pairs that should not mix.
    param($Context, $Setting, $Privileged, [string[]]$Pair, [bool]$Compare, [string]$SearchBase)
    $all = New-Collection
    $people = [ordered]@{}
    $edges = @{}
    $accesses = New-Object System.Collections.Generic.List[object]
    $note = {
        param($Person, $Flag, $Path)
        if (-not $people.Contains($Person.DN)) { $people[$Person.DN] = @{ Person = $Person; Flags = New-Object System.Collections.Generic.List[object]; Paths = New-Object System.Collections.Generic.List[string] } }
        $people[$Person.DN].Flags.Add($Flag)
        if ($Path) { $people[$Person.DN].Paths.Add($Path) }
    }

    Write-Progress -Activity 'Audit' -Status "Reading permissions in $($Context.Domain)" -PercentComplete 25
    try {
        $rules = @(Get-DirectoryRule -Context $Context)
        foreach ($set in @($rules | Group-Object Trustee)) {
            $rights = @($set.Group | ForEach-Object { "$($script:RightNames[$_.Right]) in $(Get-NameFromDN $_.Where)" } | Select-Object -Unique)
            $serious = @($set.Group | Where-Object { $_.Right -in 'FullControl', 'Replicate', 'ChangePermissions', 'EditAll' }).Count -gt 0
            $level = 'Review'
            if ($serious) { $level = 'High' }
            $text = $rights -join '; '
            if ($rights.Count -gt 4) { $text = ($rights[0..3] -join '; ') + "; and $($rights.Count - 4) more" }
            $sid = $set.Name
            $access = $null
            try { $access = Resolve-GroupAccess -Context $Context -Identity $sid } catch { $access = $null }
            if ($access) {
                $accesses.Add($access)
                foreach ($entry in $access.Rows) { & $note $entry.Person (New-AuditFlag 'DirectRight' $level "Through $($access.Group.Name), can $text.") ($entry.Paths[0]) }
                continue
            }
            $account = $null
            if ($sid -like 'S-1-5-21-*') { $account = @(Search-AccountByFilter -Context $Context -Filter "(objectSid=$sid)" -DemoTest { $_.Sid -eq $sid }.GetNewClosure())[0] }
            if (-not $account) {
                $name = $sid
                if ($script:BroadSids.ContainsKey($sid)) { $name = $script:BroadSids[$sid]; $level = 'High' }
                $account = [PSCustomObject]@{ DN = "CN=$sid,CN=ForeignSecurityPrincipals,$($Context.SearchBase)"; Class = 'foreignSecurityPrincipal'; Name = $sid; Account = ''; DisplayName = $name; EmployeeID = ''; Email = ''; Title = ''; Department = ''; ManagerDN = ''; Control = 0; LastLogon = $null; PasswordSet = $null; Expires = $null; Created = $null; Spns = @(); OwnerDN = ''; Encryption = 0; DelegatesTo = @(); Groups = @(); PrimaryGroupSid = ''; Sid = $sid; DisabledOn = $null; Description = 'Deleted account, or one from another domain.'; Extra = @{} }
            }
            & $note $account (New-AuditFlag 'DirectRight' $level "Can $text.") ''
        }
        $all.Checks.Add((New-CheckRecord -Name "Permissions in $($Context.Domain)" -Returned $rules.Count))
    }
    catch { $all.Checks.Add((New-CheckRecord -Name "Permissions in $($Context.Domain)" -Result 'Failed' -Detail $_.Exception.Message)) }

    foreach ($dn in $Privileged.Accounts.Keys) {
        $person = $Privileged.Accounts[$dn]
        if ((Get-DnsFromDN $dn) -ne $Context.Domain -or $person.Class -ne 'user' -or -not $person.Email -or $person.Spns.Count) { continue }
        if ($person.Account -match '(^|[-_.])(adm|admin|da|t0|tier0)([-_.]|$)') { continue }
        & $note $person (New-AuditFlag 'EverydayAdmin' 'High' "An everyday account with a mailbox has admin rights through $(@($Privileged.Map[$dn] | Select-Object -Unique) -join ', ').") ''
    }
    # So the memberships that give those rights can be reviewed and removed too.
    foreach ($target in @(Get-PrivilegedTarget -DomainSid $Context.DomainSid)) { try { $accesses.Add((Resolve-GroupAccess -Context $Context -Identity $target.Sid)) } catch { Write-Verbose "Skipped $($target.Sid)" } }

    if ($Compare) {
        Write-Progress -Activity 'Audit' -Status "Comparing teammates in $($Context.Domain)" -PercentComplete 55
        $filter = '(&(objectCategory=person)(objectClass=user)(!(userAccountControl:1.2.840.113556.1.4.803:=2))(department=*))'
        $staff = @(Search-DirectoryAccount -Context $Context -Purpose 'Teammates' -Filter $filter -DemoTest { $_.Class -eq 'user' -and $_.Department -and -not ($_.Control -band 2) } -SearchBase $SearchBase)
        foreach ($team in @($staff | Group-Object Department | Where-Object { $_.Count -ge 4 })) {
            $counts = @($team.Group | ForEach-Object { @($_.Groups).Count } | Sort-Object)
            $middle = $counts[[int][Math]::Floor(($counts.Count - 1) / 2)]
            foreach ($person in $team.Group) {
                $mine = @($person.Groups).Count
                if ($mine -ge 2 * [Math]::Max(1, $middle) -and $mine - $middle -ge $Setting.OutlierGap) { & $note $person (New-AuditFlag 'Outlier' 'Review' "In $mine groups. Teammates in $($team.Name) are usually in $middle.") '' }
            }
        }
        $all.Checks.Add((New-CheckRecord -Name "Teammates in $($Context.Domain)" -Returned $staff.Count))
    }

    foreach ($line in $Pair) {
        $names = @($line -split '\s+\+\s+|\s*\|\s*' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        if ($names.Count -ne 2) { $all.Checks.Add((New-CheckRecord -Name $line -Result 'Failed' -Detail 'Write each pair as: First group + Second group')); continue }
        try {
            $first = Resolve-GroupAccess -Context $Context -Identity $names[0]
            $second = Resolve-GroupAccess -Context $Context -Identity $names[1]
        }
        catch { $all.Checks.Add((New-CheckRecord -Name $line -Result 'Failed' -Detail $_.Exception.Message)); continue }
        $accesses.Add($first); $accesses.Add($second)
        $other = @{}
        foreach ($entry in $second.Rows) { $other[$entry.Person.DN] = $entry }
        foreach ($entry in $first.Rows) {
            if ($entry.Person.Class -in 'unresolved', 'foreignSecurityPrincipal' -or -not $other.ContainsKey($entry.Person.DN)) { continue }
            & $note $entry.Person (New-AuditFlag 'ToxicPair' 'High' "Is in both $($first.Group.Name) and $($second.Group.Name).") $entry.Paths[0]
            $people[$entry.Person.DN].Paths.Add($other[$entry.Person.DN].Paths[0])
        }
        foreach ($check in @($first.Checks) + @($second.Checks)) { $all.Checks.Add($check) }
    }

    $byDN = @{}
    foreach ($entry in $people.Values) {
        $adminThrough = @()
        if ($Privileged.Map.ContainsKey($entry.Person.DN)) { $adminThrough = @($Privileged.Map[$entry.Person.DN] | Select-Object -Unique) }
        $row = ConvertTo-AuditRow -Person $entry.Person -PrivilegedGroups $adminThrough -StaleDays $Setting.StaleDays -PasswordDays $Setting.PasswordDays -Now $Setting.Now -ServicePattern $Setting.ServicePattern
        $row.Flags = $entry.Flags.ToArray()
        $row.Level = Get-HighestLevel $row.Flags
        $row.Paths = @($entry.Paths | Select-Object -Unique)
        $all.Rows.Add($row)
        $byDN[$row.DN] = $row
    }
    foreach ($access in $accesses) { Add-MembershipEdge -Context $Context -All $all -Edges $edges -Access $access -ByDN $byDN }
    $keep = @($all.Members | Where-Object { $byDN.ContainsKey($_.DN) })
    $all.Members.Clear()
    foreach ($item in $keep) { $all.Members.Add($item) }
    $all
}

function Get-DomainCollection {
    param($Context)
    $all = New-Collection
    Write-Progress -Activity 'Audit' -Status "Reading settings of $($Context.Domain)" -PercentComplete 50
    $read = Get-DomainSetting -Context $Context
    $v = $read.Value
    $add = {
        param([string]$Name, [string]$Now, [string]$Level, [string]$Reason, [string]$Good, [string]$Code = 'DomainSetting')
        $flags = @()
        if ($Level) { $flag = New-AuditFlag $Code $Level $Reason; $flag.Advice = $Good; $flags = @($flag) }
        $all.Rows.Add([PSCustomObject][ordered]@{
                Group = ''; Name = $Name; Account = ''; EmployeeID = ''; Kind = 'Setting'; Status = $Now; Access = ''; Paths = @(); Level = Get-HighestLevel $flags; Flags = $flags; Services = ''; AdminThrough = ''; GroupCount = 0
                Title = ''; Department = ''; Manager = ''; Email = ''; LeftOn = ''; DisabledOn = ''; LastLogon = ''; PasswordSet = ''; Created = ''; Description = ''; Domain = $Context.Domain; DN = "$($Context.Domain): $Name"; ManagerDN = ''; Extra = @{}
            })
    }
    $p = 'PasswordSetting'
    if ($v.ContainsKey('MinLength')) {
        $level = ''; if ($v.MinLength -lt 8) { $level = 'High' } elseif ($v.MinLength -lt 12) { $level = 'Review' }
        & $add 'Shortest password allowed' "$($v.MinLength) characters" $level "Passwords can be as short as $($v.MinLength) characters." 'Raise it to 12 or more.' $p
        & $add 'Password complexity' $(if ($v.Complexity) { 'On' } else { 'Off' }) $(if (-not $v.Complexity) { 'Review' }) 'Simple passwords are accepted.' 'Turn it on, or use long passphrases with a banned-password list.' $p
        & $add 'Reversible password storage' $(if ($v.Reversible) { 'On' } else { 'Off' }) $(if ($v.Reversible) { 'High' }) 'New passwords are stored in a form that can be turned back into plain text.' 'Turn it off, then have everyone change their password.' $p
        $level = ''; if ($v.Lockout -eq 0) { $level = 'High' } elseif ($v.Lockout -gt 10) { $level = 'Review' }
        & $add 'Lockout after wrong passwords' $(if ($v.Lockout) { "$($v.Lockout) tries" } else { 'Never' }) $level $(if ($v.Lockout) { "It takes $($v.Lockout) wrong tries to lock an account." } else { 'Accounts never lock, so passwords can be guessed without limit.' }) 'Lock accounts after 10 wrong tries or fewer.' $p
        & $add 'Old passwords remembered' "$($v.History)" $(if ($v.History -lt 4) { 'Review' }) 'People can go back to an old password quickly.' 'Remember at least the last 4 passwords. Many companies use 24.' $p
        & $add 'Password change' $(if ($v.MaxAge) { "Every $($v.MaxAge) days" } else { 'Not forced' }) '' '' '' $p
    }
    if ($v.ContainsKey('FineGrained')) { & $add 'Extra password policies' $(if ($v.FineGrainedHidden) { 'Not visible to your account' } elseif (@($v.FineGrained).Count) { @($v.FineGrained) -join '; ' } else { 'None' }) $(if ($v.FineGrainedHidden) { 'Info' }) 'AD shows these policies only to admins, so there may be some.' 'Ask a domain admin whether there are any.' $p }
    if ($v.ContainsKey('Laps')) { & $add 'Local admin passwords managed (LAPS)' "$($v.Laps)% of computers" $(if ($v.Laps -lt 50) { 'High' } elseif ($v.Laps -lt 95) { 'Review' }) "On $(100 - $v.Laps)% of computers, the local admin password is not managed, so one stolen password may open many computers." 'Turn on Windows LAPS for the remaining computers.' $p }
    if ($v.ContainsKey('Gpp')) { & $add 'Passwords in group policy files' "$(@($v.Gpp).Count) found" $(if (@($v.Gpp).Count) { 'High' }) "Anyone in the domain can read these passwords: $(@($v.Gpp) -join '; ')." 'Remove the files and change every password that was in them.' $p }
    if ($v.ContainsKey('KrbtgtDays')) { & $add 'krbtgt password age' "$($v.KrbtgtDays) days" $(if ($v.KrbtgtDays -gt 365) { 'High' } elseif ($v.KrbtgtDays -gt 180) { 'Review' }) "The key that protects every sign-in ticket is $($v.KrbtgtDays) days old." 'Change it twice, with at least 10 hours between, using Microsoft''s guidance.' }
    if ($v.ContainsKey('MachineQuota')) { & $add 'Computers any user can add' "$($v.MachineQuota)" $(if ($v.MachineQuota -gt 0) { 'Review' }) "Any user can add $($v.MachineQuota) computers to the domain, which some attacks rely on." 'Set it to 0 and give the right to the team that needs it.' }
    if ($v.ContainsKey('Guest')) { & $add 'Guest account' $(if ($v.Guest) { 'On' } else { 'Off' }) $(if ($v.Guest) { 'High' }) 'The Guest account is turned on.' 'Disable it.' }
    if ($v.ContainsKey('RecycleBin')) { & $add 'AD recycle bin' $(if ($v.RecycleBin) { 'On' } else { 'Off' }) $(if (-not $v.RecycleBin) { 'Review' }) 'Deleted accounts and groups cannot be brought back easily.' 'Turn it on. It cannot be turned off again.' }
    if ($v.ContainsKey('Level')) { & $add 'Domain level' $v.Level $(if ($v.Level -match '200[038]|2012') { 'Review' }) 'The domain runs at an old level, without newer protections.' 'Raise it to 2016 or later once every domain controller supports it.' }
    if ($v.ContainsKey('OldControllers')) { & $add 'Old domain controllers' "$(@($v.OldControllers).Count)" $(if (@($v.OldControllers).Count) { 'High' }) "These no longer get security updates: $(@($v.OldControllers) -join '; ')." 'Replace them.' }
    if ($v.ContainsKey('Trusts')) { & $add 'Trusted domains' $(if (@($v.Trusts).Count) { @($v.Trusts) -join '; ' } else { 'None' }) $(if (@($v.Trusts).Count) { 'Info' }) 'People from these domains can be given access here.' 'Confirm each trust is still needed.' }
    foreach ($name in $read.Problems.Keys) { $all.Checks.Add((New-CheckRecord -Name "$name in $($Context.Domain)" -Result 'Failed' -Detail $read.Problems[$name])) }
    $all.Checks.Add((New-CheckRecord -Name "Settings of $($Context.Domain)" -Returned $all.Rows.Count))
    $all
}
