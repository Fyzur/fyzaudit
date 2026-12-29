# Look up: details, groups, members and managers for many users or groups at once.

function New-LookupSet {
    # Columns are "Id|Label", with a leading "-" for ones that start hidden.
    param([string]$Id, [string]$Label, [string[]]$Columns, $Rows)
    @{
        id = $Id; label = $Label; rows = @($Rows)
        columns = @(foreach ($column in $Columns) { $part = $column.TrimStart('-') -split '\|'; @{ id = $part[0]; label = $part[1]; on = -not $column.StartsWith('-') } })
    }
}

function ConvertTo-PersonRecord {
    param($Account, [string[]]$Extra, [string]$ServicePattern)
    $row = ConvertTo-AuditRow -Person $Account -PrivilegedGroups @() -StaleDays 90 -Now ([DateTime]::UtcNow) -ServicePattern $ServicePattern
    $computed = 0
    $null = [int]::TryParse([string]$Account.Extra['msDS-User-Account-Control-Computed'], [ref]$computed)
    $known = $row.Status -ne 'Unknown'
    $record = [ordered]@{
        Name = $row.Name; Account = $row.Account; EmployeeID = $row.EmployeeID; Kind = $row.Kind; Status = $row.Status
        Locked = $(if (-not $known) { '' } elseif ($computed -band 0x10) { 'Yes' } else { 'No' })
        Title = $row.Title; Department = $row.Department; Company = [string]$Account.Extra['company']; Office = [string]$Account.Extra['physicalDeliveryOfficeName']; Phone = [string]$Account.Extra['telephoneNumber']
        Email = $row.Email; Manager = $row.Manager; ManagerEmail = ''; LastLogon = $row.LastLogon; PasswordSet = $row.PasswordSet
        PasswordExpires = $(if (-not $known) { '' } elseif ($Account.Control -band 0x10000) { 'Never' } elseif ($computed -band 0x800000) { 'Expired' } else { 'Yes' })
        Expires = Format-AuditDate $Account.Expires; Created = $row.Created; Services = $row.Services; Description = $row.Description; DN = $row.DN
    }
    foreach ($name in $Extra) { $record["x_$name"] = [string]$Account.Extra[$name] }
    [PSCustomObject]$record
}

function Get-ManagerRecord {
    # One line per manager, with the people in this lookup who report to them.
    param($Context, $People)
    $teams = [ordered]@{}
    foreach ($person in $People) {
        $manager = [string]$person.ManagerDN
        if (-not $manager) { continue }
        if (-not $teams.Contains($manager)) { $teams[$manager] = @{} }
        $name = $person.DisplayName
        if (-not $name) { $name = $person.Name }
        $teams[$manager][$person.DN] = $name
    }
    $found = @{}
    foreach ($account in @(Get-DirectoryAccountSet -Context $Context -DN @($teams.Keys))) { $found[$account.DN] = $account }
    foreach ($dn in $teams.Keys) {
        $account = $found[$dn]
        $team = @($teams[$dn].Values | Sort-Object)
        if ($account) {
            $name = $account.DisplayName
            if (-not $name) { $name = $account.Name }
            $status = 'Enabled'
            if ($account.Hidden) { $status = 'Unknown' } elseif ($account.Control -band 2) { $status = 'Disabled' }
            [PSCustomObject]@{ Name = $name; Account = $account.Account; Status = $status; Title = $account.Title; Department = $account.Department; Email = $account.Email; Manager = Get-NameFromDN $account.ManagerDN; People = $team.Count; Team = $team -join '; '; DN = $dn }
        }
        else { [PSCustomObject]@{ Name = Get-NameFromDN $dn; Account = ''; Status = 'Could not be read'; Title = ''; Department = ''; Email = ''; Manager = ''; People = $team.Count; Team = $team -join '; '; DN = $dn } }
    }
}

$script:ManagerColumns = 'Name|Manager', 'Account|Account', 'Title|Title', 'Department|Department', 'Email|Email', 'People|People', 'Team|Who reports to them', 'Status|Status', '-Manager|Their manager', '-DN|AD location'

function Get-DirectoryLookup {
    <#
    .SYNOPSIS
        Looks up many users or groups at once: details, groups, members and managers.
    .PARAMETER User
        Accounts to look up, by account name, DN or UPN.
    .PARAMETER Group
        Groups to look up, by name, DN or SID.
    .PARAMETER ExtraProperty
        More AD attributes to include, by their LDAP name.
    .EXAMPLE
        (Get-DirectoryLookup -User jsmith, dcole).sets[0].rows | Format-Table
    #>
    [CmdletBinding(DefaultParameterSetName = 'User')]
    param(
        [Parameter(Mandatory, ParameterSetName = 'User')][string[]]$User,
        [Parameter(Mandatory, ParameterSetName = 'Group')][string[]]$Group,
        [string[]]$ExtraProperty = @(),
        [AllowEmptyCollection()][string[]]$ServicePrefix = $script:DefaultServicePrefix
    )
    $context = Get-AuditContext
    $context.Cache.Clear()
    $context.Parents.Clear()
    $context.Queries.Clear()
    $extra = @($ExtraProperty | Where-Object { $_ -and $_.Trim() } | ForEach-Object { $_.Trim() } | Select-Object -Unique)
    Assert-ExtraProperty -Context $context -Name $extra
    Set-ContextExtra $context (@('company', 'physicalDeliveryOfficeName', 'telephoneNumber', 'msDS-User-Account-Control-Computed') + $extra | Select-Object -Unique)
    $pattern = ConvertTo-ServicePattern $ServicePrefix
    $problems = New-Object System.Collections.Generic.List[string]
    $personColumns = @('Name|Name', 'Account|Account', 'EmployeeID|Employee ID', '-Kind|Type', 'Status|Status', '-Locked|Locked out', 'Title|Title', 'Department|Department', '-Company|Company', '-Office|Office', '-Phone|Phone', 'Email|Email', 'Manager|Manager', '-ManagerEmail|Manager email', 'LastLogon|Last sign-in', '-PasswordSet|Password set', '-PasswordExpires|Password expires', '-Expires|Account expires', '-Created|Created', '-Services|Runs', '-Description|Description')
    $extraColumns = @($extra | ForEach-Object { "x_$_|$_" })
    $wanted = @(@($User) + @($Group) | Where-Object { $_ -and $_.Trim() } | ForEach-Object { $_.Trim() } | Select-Object -Unique)
    if (-not $wanted.Count) { throw 'Nothing to look up.' }
    $position = 0
    $seen = @{}
    $people = New-Object System.Collections.Generic.List[object]

    if ($PSCmdlet.ParameterSetName -eq 'User') {
        $details = New-Object System.Collections.Generic.List[object]
        $memberships = New-Object System.Collections.Generic.List[object]
        foreach ($item in $wanted) {
            Write-Progress -Activity 'Look up' -Status $item -PercentComplete (90 * $position++ / $wanted.Count)
            try {
                $account = Get-DirectoryAccount -Context $context -Identity $item
                if ($seen.ContainsKey($account.DN)) { continue }
                $seen[$account.DN] = $true
                $people.Add($account)
                $record = ConvertTo-PersonRecord -Account $account -Extra $extra -ServicePattern $pattern
                $access = Resolve-UserAccess -Context $context -Account $account
                $record | Add-Member -NotePropertyName GroupCount -NotePropertyValue $access.Entries.Count
                $details.Add($record)
                if ($access.Check.Result -ne 'Match') { $problems.Add("$($record.Name): some groups could not be read, so the list is not complete.") }
                foreach ($entry in $access.Entries) {
                    $type = 'Direct'
                    if ($entry.Nested) { $type = 'Nested' }
                    if ($entry.Nested -and $entry.Direct) { $type = 'Direct and nested' }
                    if ($entry.Primary) { $type = 'Primary group' }
                    $memberships.Add([PSCustomObject]@{ Name = $record.Name; Account = $record.Account; Group = $entry.Group.Name; Access = $type; Path = $entry.Paths.ToArray() -join ' | '; Description = $entry.Group.Description; Owner = [string]$entry.Group.Owner; Shared = ''; GroupDN = $entry.Group.DN })
                }
            }
            catch { $problems.Add("${item}: $($_.Exception.Message)") }
        }
        # How many of the people looked up are in each group. Handy when comparing a team.
        $counts = @{}
        foreach ($row in $memberships) { $counts[$row.GroupDN] = 1 + [int]$counts[$row.GroupDN] }
        foreach ($row in $memberships) { $row.Shared = "$($counts[$row.GroupDN]) of $($details.Count)" }
        $managers = @(Get-ManagerRecord -Context $context -People $people)
        $emails = @{}
        foreach ($manager in $managers) { $emails[$manager.DN] = $manager.Email }
        for ($i = 0; $i -lt $details.Count; $i++) { $details[$i].ManagerEmail = [string]$emails[[string]$people[$i].ManagerDN] }
        $sets = @(
            New-LookupSet 'people' 'Details' @($personColumns + $extraColumns + 'GroupCount|Groups' + '-DN|AD location') $details.ToArray()
            New-LookupSet 'groups' 'Groups they are in' @('Name|Name', 'Account|Account', 'Group|Group', 'Access|Access', '-Path|Path', 'Description|Description', 'Owner|Group owner', 'Shared|Shared by', '-GroupDN|AD location') $memberships.ToArray()
            New-LookupSet 'managers' 'Managers' $script:ManagerColumns $managers
        )
    }
    else {
        $summary = New-Object System.Collections.Generic.List[object]
        $members = New-Object System.Collections.Generic.List[object]
        $nested = New-Object System.Collections.Generic.List[object]
        $managerOf = @{}
        foreach ($item in $wanted) {
            Write-Progress -Activity 'Look up' -Status $item -PercentComplete (90 * $position++ / $wanted.Count)
            try {
                $access = Resolve-GroupAccess -Context $context -Identity $item
                if ($seen.ContainsKey($access.Group.DN)) { continue }
                $seen[$access.Group.DN] = $true
                $direct = 0
                foreach ($row in $access.Rows) {
                    $record = ConvertTo-PersonRecord -Account $row.Person -Extra $extra -ServicePattern $pattern
                    $type = 'Direct'
                    if ($row.Nested) { $type = 'Nested' }
                    if ($row.Nested -and $row.Direct) { $type = 'Direct and nested' }
                    if ($row.Direct) { $direct++ }
                    $record | Add-Member -NotePropertyMembers @{ Group = $access.Group.Name; Access = $type; Path = $row.Paths.ToArray() -join ' | ' }
                    $managerOf["$($members.Count)"] = [string]$row.Person.ManagerDN
                    $members.Add($record)
                    if (-not $seen.ContainsKey($row.Person.DN)) { $seen[$row.Person.DN] = $true; $people.Add($row.Person) }
                }
                foreach ($group in $access.Nested) { $nested.Add([PSCustomObject]@{ Group = $access.Group.Name; NestedGroup = $group.NestedGroup; Path = $group.Path; Description = $group.Description }) }
                $missing = @($access.Checks | Where-Object { $_.Result -ne 'Match' })
                foreach ($check in $missing) { $problems.Add("$($check.Group): $(if ($check.NotReadable) { "$($check.NotReadable) of its members" } else { 'its members' }) could not be read, so the list is not complete. They are in a domain that cannot be reached, or hidden from $(Get-RunIdentity).") }
                $summary.Add([PSCustomObject]@{ Group = $access.Group.Name; Description = $access.Group.Description; Owner = $access.Group.Owner; People = $access.Rows.Count; Direct = $direct; NestedOnly = $access.Rows.Count - $direct; NestedGroups = $access.Nested.Count; Complete = $(if ($missing.Count) { 'No' } else { 'Yes' }); DN = $access.Group.DN })
            }
            catch { $problems.Add("${item}: $($_.Exception.Message)") }
        }
        Write-Progress -Activity 'Look up' -Status 'Reading managers' -PercentComplete 92
        $managers = @(Get-ManagerRecord -Context $context -People $people)
        $emails = @{}
        foreach ($manager in $managers) { $emails[$manager.DN] = $manager.Email }
        for ($i = 0; $i -lt $members.Count; $i++) { $members[$i].ManagerEmail = [string]$emails[$managerOf["$i"]] }
        $sets = @(
            New-LookupSet 'members' 'Members' @(@('Group|Group') + $personColumns[0..1] + 'Access|Access' + $personColumns[2..($personColumns.Count - 1)] + $extraColumns + '-Path|Path' + '-DN|AD location') $members.ToArray()
            New-LookupSet 'summary' 'Group details' @('Group|Group', 'Description|Description', 'Owner|Owner', 'People|Everyone', 'Direct|Direct', 'NestedOnly|Nested only', 'NestedGroups|Nested groups', 'Complete|Complete list', '-DN|AD location') $summary.ToArray()
            New-LookupSet 'nested' 'Nested groups' @('Group|Group', 'NestedGroup|Nested group', 'Path|Path', 'Description|Description') $nested.ToArray()
            New-LookupSet 'managers' 'Managers' $script:ManagerColumns $managers
        )
    }
    # Said once, with what to do about it, instead of once for each group.
    $hidden = @($people | Where-Object { $_.Hidden }).Count
    if ($hidden) { $problems.Insert(0, "AD hides the status, last sign-in and other details of $hidden of these $($people.Count) accounts from $(Get-RunIdentity). They show as Unknown. $(Get-HiddenAdvice)") }
    Write-Progress -Activity 'Look up' -Completed
    [PSCustomObject]@{ kind = $PSCmdlet.ParameterSetName; domain = @(Get-SelectedContext $context | ForEach-Object { $_.Domain }) -join ', '; problems = @($problems | Select-Object -Unique); sets = $sets }
}

function Export-DirectoryLookup {
    # Saves only the rows and columns that were picked.
    param($Context, $Lookup, $Choices, [string]$Format, [string]$Folder)
    $sheets = @(foreach ($choice in @($Choices)) {
            $set = @($Lookup.sets | Where-Object { $_.id -eq [string]$choice.id })[0]
            if (-not $set) { throw 'That list is no longer available. Look it up again.' }
            $columns = @($set.columns | Where-Object { @($choice.columns) -contains $_.id })
            if (-not $columns.Count) { throw 'Choose at least one column.' }
            $rows = @(foreach ($index in @($choice.rows)) { if ([int]$index -ge 0 -and [int]$index -lt $set.rows.Count) { $set.rows[[int]$index] } })
            $wide = @{ Description = 40; Path = 50; DN = 55; GroupDN = 55; Team = 50; Email = 30; ManagerEmail = 30; Group = 28; NestedGroup = 28; Name = 24; Title = 24; Services = 34 }
            @{ Name = $set.label; Rows = $rows; Columns = @($columns | ForEach-Object { $width = 16; if ($wide.ContainsKey($_.id)) { $width = $wide[$_.id] }; @{ Key = $_.id; Label = $_.label; Width = $width } }) }
        })
    $total = 0
    foreach ($sheet in $sheets) { $total += $sheet.Rows.Count }
    if (-not $total) { throw 'There is nothing to export.' }
    $null = [IO.Directory]::CreateDirectory($Folder)
    $base = Join-Path $Folder ('Lookup_' + [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss', [Globalization.CultureInfo]::InvariantCulture))
    $file = "$base.$Format"
    $suffix = 1
    while (Test-Path -LiteralPath $file) { $suffix++; $file = "${base}_$suffix.$Format" }
    if ($Format -eq 'csv') { Export-SafeCsv -Rows $sheets[0].Rows -Columns @($sheets[0].Columns | ForEach-Object { $_.Key }) -Labels @($sheets[0].Columns | ForEach-Object { $_.Label }) -Path $file }
    else { Export-AuditWorkbook -Sheets $sheets -Path $file }
    $null = Add-HistoryRecord -Folder $Folder -Context $Context -Type 'Export' -Summary "Exported $total rows from a lookup: $(@($sheets | ForEach-Object { $_.Name }) -join ', ')" -Result 'Done' -Detail @{ File = (Split-Path $file -Leaf); Rows = $total }
    $file
}

function Get-ObjectCard {
    # One user or group as it is right now: details, direct memberships, and what this person may change.
    param($Context, [string]$Identity)
    $target = Get-ChangeTarget -Context $Context -DN $Identity
    $isGroup = $target.Class -eq 'group'
    $status = 'Enabled'
    if ($isGroup) { $status = '' } elseif ($target.Hidden) { $status = 'Unknown' } elseif ($target.Control -band 2) { $status = 'Disabled' }
    $links = @()
    $missing = 0
    $total = 0
    if ($isGroup) {
        $group = Get-DirectoryGroup -Context $Context -Identity $target.DN
        $total = @($group.Members).Count
        # A very large group would take minutes to draw. The audit shows everyone.
        $first = @($group.Members | Select-Object -First 1000)
        $found = @{}
        foreach ($item in @(Get-DirectoryAccountSet -Context $Context -DN $first)) { $found[$item.DN] = $item }
        $links = @(foreach ($dn in $first) {
                $item = $found[$dn]
                if (-not $item) { $missing++; @{ DN = $dn; Name = Get-NameFromDN $dn; Note = 'Could not be read'; Kind = 'Unreadable'; Status = 'Unknown' }; continue }
                $name = $item.DisplayName
                if (-not $name) { $name = $item.Name }
                $state = 'Enabled'
                if ($item.Class -eq 'group') { $state = 'Group' } elseif ($item.Hidden -or $item.Class -eq 'foreignSecurityPrincipal') { $state = 'Unknown' } elseif ($item.Control -band 2) { $state = 'Disabled' }
                @{ DN = $dn; Name = $name; Note = (@($item.Account, $item.Title) | Where-Object { $_ }) -join ', '; Kind = $item.Class; Status = $state }
            })
    }
    else {
        $links = @(Get-DirectoryParentGroup -Context $Context -DN $target.DN | ForEach-Object { @{ DN = $_.DN; Name = $_.Name; Note = [string]$_.Description; Kind = 'group'; Status = '' } })
        $total = $links.Count
    }
    @{
        dn = $target.DN; name = $target.Name; kind = $(if ($isGroup) { 'group' } else { 'user' }); status = $status; service = [bool]($target.Spns.Count); lastLogon = Format-AuditDate $target.LastLogon
        values = $target.Values; managerName = Get-NameFromDN $target.Values.Manager; ownerName = Get-NameFromDN $target.Values.Owner
        canSet = @($target.CanSet); canDisable = $target.CanDisable; canEditMembers = $target.CanEditMembers; links = @($links | Sort-Object { $_.Name }); total = $total; missing = $missing
    }
}
