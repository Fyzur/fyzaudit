# The only file that can change Active Directory. It can add or remove a group member, turn an account on or off,
# and change five plain details. Each one can be undone. It never makes or deletes an account or a group.
# AD itself decides whether the person running the tool is allowed.

$script:MaxChanges = 100
$script:ChangeWords = @{ Remove = 'Remove'; Disable = 'Disable'; Add = 'Put back'; Join = 'Add'; Enable = 'Enable'; Set = 'Change' }
# The only details that can be changed, and the attribute behind each. Nothing that signs anyone in is on this list.
$script:EditFields = [ordered]@{
    Title       = @{ Attribute = 'title'; Label = 'job title'; For = 'user'; Max = 128 }
    Department  = @{ Attribute = 'department'; Label = 'department'; For = 'user'; Max = 64 }
    Manager     = @{ Attribute = 'manager'; Label = 'manager'; For = 'user'; Person = $true }
    Owner       = @{ Attribute = 'managedBy'; Label = 'owner'; For = 'group'; Person = $true }
    Description = @{ Attribute = 'description'; Label = 'description'; For = 'both'; Max = 1024 }
}

function Get-ChangeTarget {
    # Reads an object as it is now, and which of its attributes this person may write.
    param($Context, [string]$DN)
    $Context = Select-Context $Context $DN
    if ($Context.Demo) {
        $item = $Context.Demo.Objects[$DN]
        if (-not $item) { throw 'It no longer exists.' }
        # In the demo you can change everything except the admin groups, to show what a refusal looks like.
        $canWrite = -not ($item.Class -eq 'group' -and $item.Sid -match '-512$|^S-1-5-32')
        return [PSCustomObject]@{ DN = $item.DN; Name = $item.Name; Class = $item.Class; Sid = $item.Sid; Control = $item.Control; Spns = @($item.Spns); LastLogon = $item.LastLogon; Owner = $item.Owner; CanEditMembers = $canWrite; CanDisable = $canWrite; Hidden = [bool]$item.Hidden
            CanSet = @($script:EditFields.Keys | Where-Object { $canWrite }); Values = @{ Title = [string]$item.Title; Department = [string]$item.Department; Manager = [string]$item.ManagerDN; Owner = [string]$item.OwnerDN; Description = [string]$item.Description }
        }
    }
    $item = Get-ADObject -Server $Context.Server -Identity $DN -Properties objectSid, userAccountControl, servicePrincipalName, lastLogonTimestamp, managedBy, allowedAttributesEffective, sAMAccountName, title, department, manager, description -ErrorAction Stop
    $allowed = @($item.allowedAttributesEffective)
    [PSCustomObject]@{
        DN = [string]$item.DistinguishedName; Name = [string]$item.Name; Class = [string]$item.ObjectClass; Sid = [string]$item.objectSid; Control = [int]$item.userAccountControl
        Spns = @($item.servicePrincipalName | Where-Object { $_ }); LastLogon = ConvertFrom-FileTimeValue $item.lastLogonTimestamp; Owner = Get-NameFromDN ([string]$item.managedBy)
        CanEditMembers = $allowed -contains 'member'; CanDisable = $allowed -contains 'userAccountControl'
        Hidden = Test-HiddenAccount -Class ([string]$item.ObjectClass) -Control $item.userAccountControl
        CanSet = @($script:EditFields.Keys | Where-Object { $allowed -contains $script:EditFields[$_].Attribute })
        Values = @{ Title = [string]$item.title; Department = [string]$item.department; Manager = [string]$item.manager; Owner = [string]$item.managedBy; Description = [string]@($item.description)[0] }
    }
}

function Test-DirectMember {
    param($Context, [string]$GroupDN, [string]$MemberDN)
    $Context = Select-Context $Context $GroupDN
    if ($Context.Demo) { return $Context.Demo.Objects[$GroupDN].Members -contains $MemberDN }
    [bool]@(Get-ADObject -Server $Context.Server -SearchBase $GroupDN -SearchScope Base -LDAPFilter "(member=$(ConvertTo-LdapValue $MemberDN))" -ErrorAction Stop).Count
}

function Get-MySid {
    param($Context)
    if ($Context.Demo) { return '' }
    [string][Security.Principal.WindowsIdentity]::GetCurrent().User.Value
}

function New-ChangePlan {
    # Checks every requested change against AD as it is right now. Nothing is changed here.
    param($Context, $Items)
    $Items = @($Items)
    if (-not $Items.Count) { throw 'Choose at least one item first.' }
    if ($Items.Count -gt $script:MaxChanges) { throw "Choose $script:MaxChanges items or fewer at a time." }
    $me = Get-MySid $Context
    $seen = @{}
    foreach ($item in $Items) {
        $action = [string]$item.Action
        if (-not $script:ChangeWords.ContainsKey($action)) { throw "Unknown change '$action'." }
        $key = "$action|$($item.GroupDN)|$($item.DN)|$($item.Field)"
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        $plan = [PSCustomObject]@{ Action = $action; Name = [string]$item.Name; DN = [string]$item.DN; Group = [string]$item.Group; GroupDN = [string]$item.GroupDN; Field = [string]$item.Field; Label = ''; Value = ([string]$item.Value).Trim(); ValueName = ''; Old = ''; OldName = ''; State = 'Ready'; Message = ''; Warning = '' }
        try {
            $target = Get-ChangeTarget -Context $Context -DN $plan.DN
            # A trusted-domain member is named after its SID, so keep the readable name.
            if ($target.Class -ne 'foreignSecurityPrincipal' -or -not $plan.Name) { $plan.Name = $target.Name }
            $service = $target.Spns.Count -gt 0 -or $target.Class -like 'msDS-*'
            if ($action -eq 'Set') { Test-DetailChange -Context $Context -Plan $plan -Target $target -Me $me }
            elseif ($action -in 'Remove', 'Add', 'Join') {
                $group = Get-ChangeTarget -Context $Context -DN $plan.GroupDN
                $plan.Group = $group.Name
                $isMember = Test-DirectMember -Context $Context -GroupDN $group.DN -MemberDN $target.DN
                if ($action -eq 'Remove' -and -not $isMember) { $plan.State = 'Skip'; $plan.Message = 'Already removed.' }
                elseif ($action -in 'Add', 'Join' -and $isMember) { $plan.State = 'Skip'; $plan.Message = 'Already a member.' }
                elseif ($action -eq 'Remove' -and $me -and $target.Sid -eq $me) { $plan.State = 'Blocked'; $plan.Message = 'This is your own account. Ask someone else to make this change.' }
                elseif ($action -eq 'Remove' -and $target.Sid -match '^S-1-5-21-.*-(500|512)$' -and $group.Sid -match '-512$|^S-1-5-32-544$') { $plan.State = 'Blocked'; $plan.Message = 'Removing this could lock everyone out of the domain, so the tool will not do it.' }
                elseif (-not $group.CanEditMembers) {
                    $plan.State = 'NoRights'; $plan.Message = "You do not have permission to change the members of $($group.Name)."
                    if ($group.Owner) { $plan.Message += " Ask its owner, $($group.Owner), or an AD admin." } else { $plan.Message += ' Ask an AD admin.' }
                }
                if ($action -eq 'Join' -and $plan.State -eq 'Ready') {
                    if ($group.Class -ne 'group') { $plan.State = 'Blocked'; $plan.Message = "$($group.Name) is not a group." }
                    elseif ($group.DN -eq $target.DN) { $plan.State = 'Blocked'; $plan.Message = 'A group cannot be a member of itself.' }
                    # Nobody gives themselves access here, even when AD would let them.
                    elseif ($me -and $target.Sid -eq $me) { $plan.State = 'Blocked'; $plan.Message = 'This is your own account. Ask someone else to give you access.' }
                    elseif (Test-AdminGroup -Context $Context -Group $group) { $plan.Warning = "This gives $($target.Name) admin rights in the domain." }
                    elseif ($target.Class -eq 'group') { $plan.Warning = "Everyone in $($target.Name) gets the access of $($group.Name)." }
                    elseif ($target.Hidden) { $plan.Warning = 'AD hides from you whether this account is turned on.' }
                    elseif ($target.Class -eq 'user' -and $target.Control -band 2) { $plan.Warning = 'This account is disabled.' }
                }
                if ($action -eq 'Remove' -and $target.Class -eq 'group') { $plan.Warning = "Everyone in $($target.Name) loses the access they get through $($group.Name)." }
                elseif ($action -eq 'Remove' -and $service) { $plan.Warning = 'This is a service account. Check with its owner first, because the service may stop working.' }
            }
            else {
                $off = [bool]($target.Control -band 2)
                if ($target.Hidden) { $plan.State = 'NoRights'; $plan.Message = "AD hides from you whether $($target.Name) is turned on, so it cannot be changed safely. $(Get-HiddenAdvice)" }
                elseif ($action -eq 'Disable' -and $off) { $plan.State = 'Skip'; $plan.Message = 'Already disabled.' }
                elseif ($action -eq 'Enable' -and -not $off) { $plan.State = 'Skip'; $plan.Message = 'Already enabled.' }
                elseif ($target.Class -in 'group', 'contact', 'foreignSecurityPrincipal') { $plan.State = 'Blocked'; $plan.Message = 'Only accounts can be disabled.' }
                elseif ($me -and $target.Sid -eq $me) { $plan.State = 'Blocked'; $plan.Message = 'This is your own account.' }
                elseif ($target.Sid -match '^S-1-5-21-.*-(500|502)$' -or $target.Control -band 0x2000) { $plan.State = 'Blocked'; $plan.Message = 'The domain depends on this account, so the tool will not disable it.' }
                elseif (-not $target.CanDisable) { $plan.State = 'NoRights'; $plan.Message = "You do not have permission to enable or disable $($target.Name). Ask an AD admin." }
                if ($action -eq 'Disable' -and ($service -or $target.Spns.Count)) {
                    $plan.Warning = 'This is a service account. Anything that signs in with it will stop.'
                    if ($target.LastLogon) { $plan.Warning += " Last sign-in: $(Format-AuditDate $target.LastLogon)." }
                }
            }
        }
        catch { $plan.State = 'Blocked'; $plan.Message = "It could not be read here: $($_.Exception.Message)" }
        if ($plan.State -ne 'Ready') { $plan.Warning = '' }
        $plan
    }
}

function Test-AdminGroup {
    # The built-in admin groups, and anything nested in one of them.
    param($Context, $Group)
    $admin = '-(512|518|519)$|^S-1-5-32-(544|548|549|551)$'
    if ($Group.Sid -match $admin) { return $true }
    foreach ($parent in @(Get-DirectoryParentGroup -Context $Context -DN $Group.DN -Recurse)) { if ((Get-DirectoryGroup -Context $Context -Identity $parent.DN).Sid -match $admin) { return $true } }
    $false
}

function Test-DetailChange {
    # Fills in a plan that changes one plain detail, or says why it cannot be done.
    param($Context, $Plan, $Target, [string]$Me)
    $field = $script:EditFields[$Plan.Field]
    if (-not $field) { throw "The tool cannot change '$($Plan.Field)'." }
    $Plan.Label = $field.Label
    $Plan.Old = [string]$Target.Values[$Plan.Field]
    $Plan.OldName = $Plan.Old
    $Plan.ValueName = $Plan.Value
    $kind = 'user'
    if ($Target.Class -eq 'group') { $kind = 'group' }
    if ($field.Person) {
        $Plan.OldName = Get-NameFromDN $Plan.Old
        $Plan.ValueName = ''
        if ($Plan.Value) {
            $person = Get-ChangeTarget -Context $Context -DN $Plan.Value
            $Plan.Value = $person.DN; $Plan.ValueName = $person.Name
            if ($person.DN -eq $Target.DN) { $Plan.State = 'Blocked'; $Plan.Message = "Nobody can be their own $($field.Label)."; return }
            if ($person.Class -ne 'user' -and -not ($Plan.Field -eq 'Owner' -and $person.Class -eq 'group')) { $Plan.State = 'Blocked'; $Plan.Message = "$($person.Name) is not a person."; return }
            if ($person.Control -band 2) { $Plan.Warning = "$($person.Name) is disabled." }
        }
    }
    elseif ($Plan.Value.Length -gt $field.Max) { $Plan.State = 'Blocked'; $Plan.Message = "Use $($field.Max) characters or fewer."; return }
    if ($field.For -ne 'both' -and $field.For -ne $kind) { $Plan.State = 'Blocked'; $Plan.Message = "A $kind has no $($field.Label)." }
    elseif ($Plan.Value -ceq $Plan.Old) { $Plan.State = 'Skip'; $Plan.Message = 'Already set to this.' }
    elseif ($Me -and $Target.Sid -eq $Me) { $Plan.State = 'Blocked'; $Plan.Message = 'This is your own account. Ask someone else to make this change.' }
    elseif ($Target.CanSet -notcontains $Plan.Field) { $Plan.State = 'NoRights'; $Plan.Message = "You do not have permission to change the $($field.Label) of $($Target.Name). Ask an AD admin." }
}

function Set-DirectoryChange {
    # Every write the tool can make.
    param($Context, $Plan)
    $place = $Plan.GroupDN
    if (-not $place) { $place = $Plan.DN }
    $Context = Select-Context $Context $place
    if ($Context.Demo) {
        $objects = $Context.Demo.Objects
        switch ($Plan.Action) {
            'Remove' { $objects[$Plan.GroupDN].Members = @($objects[$Plan.GroupDN].Members | Where-Object { $_ -ne $Plan.DN }) }
            { $_ -in 'Add', 'Join' } { $objects[$Plan.GroupDN].Members = @($objects[$Plan.GroupDN].Members) + $Plan.DN }
            'Disable' { $objects[$Plan.DN].Control = $objects[$Plan.DN].Control -bor 2 }
            'Enable' { $objects[$Plan.DN].Control = $objects[$Plan.DN].Control -band (-bnot 2) }
            'Set' {
                $name = @{ Manager = 'ManagerDN'; Owner = 'OwnerDN' }[$Plan.Field]
                if (-not $name) { $name = $Plan.Field }
                $objects[$Plan.DN].$name = $Plan.Value
                if ($Plan.Field -eq 'Owner') { $objects[$Plan.DN].Owner = Get-NameFromDN $Plan.Value }
            }
        }
        Update-DemoMembership $objects
        return
    }
    switch ($Plan.Action) {
        'Remove' { Set-ADObject -Server $Context.Server -Identity $Plan.GroupDN -Remove @{ member = $Plan.DN } -Confirm:$false -ErrorAction Stop }
        { $_ -in 'Add', 'Join' } { Set-ADObject -Server $Context.Server -Identity $Plan.GroupDN -Add @{ member = $Plan.DN } -Confirm:$false -ErrorAction Stop }
        'Disable' { Disable-ADAccount -Server $Context.Server -Identity $Plan.DN -Confirm:$false -ErrorAction Stop }
        'Enable' { Enable-ADAccount -Server $Context.Server -Identity $Plan.DN -Confirm:$false -ErrorAction Stop }
        'Set' {
            $attribute = $script:EditFields[$Plan.Field].Attribute
            if ($Plan.Value) { Set-ADObject -Server $Context.Server -Identity $Plan.DN -Replace @{ $attribute = $Plan.Value } -Confirm:$false -ErrorAction Stop }
            else { Set-ADObject -Server $Context.Server -Identity $Plan.DN -Clear $attribute -Confirm:$false -ErrorAction Stop }
        }
    }
}

function Invoke-ChangePlan {
    # Makes the changes one at a time. Checks each again first, confirms it afterwards, and records it.
    param($Context, $Plans, [string]$Reason, [string]$HistoryFolder)
    $ready = @($Plans | Where-Object { $_.State -eq 'Ready' })
    if (-not $ready.Count) { throw 'There is nothing that can be changed.' }
    if (-not $Reason.Trim()) { throw 'Give a reason or ticket number.' }
    # If the history cannot be written, stop before changing anything.
    $batch = Add-HistoryRecord -Folder $HistoryFolder -Context $Context -Type 'Change started' -Summary "$($ready.Count) changes requested" -Result 'Started' -Detail @{ Reason = $Reason.Trim() }

    foreach ($plan in $ready) {
        $result = 'Failed'; $message = ''
        $fresh = @(New-ChangePlan -Context $Context -Items @($plan))[0]
        if ($fresh.State -ne 'Ready') { $result = 'Not changed'; $message = $fresh.Message }
        elseif ($plan.Action -eq 'Set' -and $fresh.Old -cne $plan.Old) { $result = 'Not changed'; $message = 'Someone changed this in the meantime. Look at it again first.' }
        else {
            try {
                Set-DirectoryChange -Context $Context -Plan $plan
                $done = switch ($plan.Action) {
                    'Remove' { -not (Test-DirectMember -Context $Context -GroupDN $plan.GroupDN -MemberDN $plan.DN) }
                    { $_ -in 'Add', 'Join' } { Test-DirectMember -Context $Context -GroupDN $plan.GroupDN -MemberDN $plan.DN }
                    'Disable' { [bool]((Get-ChangeTarget -Context $Context -DN $plan.DN).Control -band 2) }
                    'Enable' { -not ((Get-ChangeTarget -Context $Context -DN $plan.DN).Control -band 2) }
                    'Set' { [string](Get-ChangeTarget -Context $Context -DN $plan.DN).Values[$plan.Field] -ceq $plan.Value }
                }
                if ($done) { $result = 'Done' } else { $message = 'AD accepted the change, but it does not show yet. Check it by hand.' }
            }
            catch {
                $message = $_.Exception.Message
                if ($_.Exception -is [UnauthorizedAccessException] -or $message -match 'insufficient access|access is denied') { $message = 'AD refused: you do not have permission for this change.' }
            }
        }
        $summary = switch ($plan.Action) {
            'Remove' { "Removed $($fresh.Name) from $($fresh.Group)" }
            'Add' { "Put $($fresh.Name) back in $($fresh.Group)" }
            'Disable' { "Disabled $($fresh.Name)" }
            'Enable' { "Enabled $($fresh.Name)" }
            'Join' { "Added $($fresh.Name) to $($fresh.Group)" }
            'Set' { "Changed the $($fresh.Label) of $($fresh.Name) from $(if ($fresh.OldName) { $fresh.OldName } else { 'nothing' }) to $(if ($fresh.ValueName) { $fresh.ValueName } else { 'nothing' })" }
        }
        if ($result -ne 'Done') { $summary = "$($script:ChangeWords[$plan.Action]) $($fresh.Name)$(if ($plan.GroupDN) { ", group $($fresh.Group)" }): not done" }
        $record = ''
        try {
            $place = $plan.GroupDN
            if (-not $place) { $place = $plan.DN }
            $record = Add-HistoryRecord -Folder $HistoryFolder -Context (Select-Context $Context $place) -Type 'Change' -Summary $summary -Result $result -Detail @{
                Action = $plan.Action; Name = $fresh.Name; DN = $plan.DN; Group = $fresh.Group; GroupDN = $plan.GroupDN; Field = $plan.Field; Label = $fresh.Label; Value = $plan.Value; ValueName = $fresh.ValueName; Old = $plan.Old; OldName = $fresh.OldName; Reason = $Reason.Trim(); Message = $message; Batch = $batch; Server = $Context.Server
            }
        }
        catch { $message = "$message The history could not be updated, so the remaining changes were stopped.".Trim() }
        [PSCustomObject]@{ Id = $record; Action = $plan.Action; DN = $plan.DN; Name = $fresh.Name; Group = $fresh.Group; GroupDN = $plan.GroupDN; Field = $plan.Field; Label = $fresh.Label; ValueName = $fresh.ValueName; OldName = $fresh.OldName; Result = $result; Message = $message }
        if (-not $record) { break }
    }
}
