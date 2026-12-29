# A small made-up company, so anyone can try the tool without a domain. Nobody here is real.

function New-DemoDirectory {
    $now = [DateTime]::UtcNow
    $base = 'DC=corp,DC=example'
    $domainSid = 'S-1-5-21-1000000001-2000000002-3000000003'
    $objects = @{}

    $addUser = {
        param($Sam, $Name, $Title, $Dept, $Manager, $LastLogonDays, $Control = 512, $CreatedDays = 900, $ExpiresDays = $null, $Class = 'user', $Primary = 513)
        $id = 1100 + $objects.Count
        $ou = 'Staff'
        if ($Class -ne 'user' -or $Sam -match '^(svc|sa-)') { $ou = 'Service Accounts' }
        $dn = 'CN={0},OU={1},{2}' -f $Name.Replace(',', '\,'), $ou, $base
        $last = $null
        if ($null -ne $LastLogonDays) { $last = $now.AddDays(-$LastLogonDays) }
        $expires = $null
        if ($null -ne $ExpiresDays) { $expires = $now.AddDays(-$ExpiresDays) }
        if ($Class -eq 'computer') { $ou = 'Computers' }
        $employee = ''
        $mail = ''
        if ($ou -eq 'Staff') { $employee = [string](40000 + $id); $mail = "$Sam@corp.example" }
        $managerDN = ''
        if ($Manager) { $managerDN = "CN=$($Manager.Replace(',', '\,')),OU=Staff,$base" }
        $objects[$dn] = [PSCustomObject]@{
            DN = $dn; Class = $Class; Name = $Name; Account = $Sam; DisplayName = $Name; EmployeeID = $employee; Email = $mail
            Title = $Title; Department = $Dept; ManagerDN = $managerDN; Control = $Control; LastLogon = $last
            PasswordSet = $now.AddDays(-[Math]::Min($CreatedDays, 60)); Expires = $expires; Created = $now.AddDays(-$CreatedDays); Spns = @(); OwnerDN = ''; DisabledOn = $null
            Sid = "$domainSid-$id"; Description = ''; PrimaryGroupSid = "$domainSid-$Primary"; LockedOut = $false; LastBadPassword = $null
            Office = 'Head office'; Changed = $now.AddDays(-5); Members = @(); Owner = ''
        }
    }
    $addGroup = {
        param($Name, $Description, $Sid, [string[]]$MemberNames, $Owner = '', [string[]]$RawMembers = @())
        if (-not $Sid) { $Sid = "$domainSid-$(1100 + $objects.Count)" }
        $dn = "CN=$Name,OU=Groups,$base"
        $objects[$dn] = [PSCustomObject]@{
            DN = $dn; Class = 'group'; Name = $Name; Account = $Name; DisplayName = ''; EmployeeID = ''; Email = ''; Title = ''; Department = ''
            ManagerDN = ''; Control = 0; LastLogon = $null; PasswordSet = $null; Expires = $null; Created = $now.AddDays(-1200); Spns = @(); OwnerDN = ''; DisabledOn = $null
            Sid = $Sid; Description = $Description; Owner = $Owner; MemberNames = $MemberNames; Members = @($RawMembers)
        }
    }

    & $addUser 'mreyes' 'Reyes, Maria' 'Finance Director' 'Finance' $null 1
    & $addUser 'dcole' 'Cole, Dana' 'AP Manager' 'Finance' 'Reyes, Maria' 2
    & $addUser 'tnguyen' 'Nguyen, Tim' 'AP Specialist' 'Finance' 'Cole, Dana' 1
    & $addUser 'lbrandt' 'Brandt, Lena' 'AP Specialist' 'Finance' 'Cole, Dana' 212 514
    & $addUser 'okafor' 'Okafor, Chidi' 'Financial Analyst' 'Finance' 'Reyes, Maria' 4
    & $addUser 'jsmith' 'Smith, Jordan' 'Contractor' 'Finance' 'Cole, Dana' 41 512 300 38
    & $addUser 'pwalsh' 'Walsh, Peter' 'Systems Engineer' 'IT' 'Ito, Kenji' 3 66048
    & $addUser 'kito' 'Ito, Kenji' 'IT Manager' 'IT' $null 1
    & $addUser 'agarcia' 'Garcia, Ana' 'Database Administrator' 'IT' 'Ito, Kenji' 147
    & $addUser 'rpatel' 'Patel, Ravi' 'Help Desk Analyst' 'IT' 'Ito, Kenji' 1
    & $addUser 'newhire' 'Lund, Freya' 'AP Specialist' 'Finance' 'Cole, Dana' $null 512 6
    & $addUser 'hbaker' 'Baker, Holly' 'Payroll Lead' 'HR' 'Reyes, Maria' 2
    & $addUser 'unused1' 'Marsh, Owen' 'Payroll Specialist' 'HR' 'Baker, Holly' $null 512 400
    & $addUser 'svc-erpsync' 'svc-erpsync' '' '' $null 0 66048 1500
    & $addUser 'gmsa-report$' 'gmsa-report' '' '' $null 0 4096 200 $null 'msDS-GroupManagedServiceAccount' 515
    & $addUser 'svc-sqlprod' 'svc-sqlprod' '' '' $null 1 66048 2100
    & $addUser 'svc-backup' 'svc-backup' '' '' 'Ito, Kenji' 0 590336 1700
    & $addUser 'svc-oldcrm' 'svc-oldcrm' '' '' $null 512 512 2600
    & $addUser 'sa-print' 'sa-print' '' '' $null 700 66050 2900
    & $addUser 'WS-1042$' 'WS-1042' '' '' $null 260 4096 1100 $null 'computer' 515
    & $addUser 'WS-2210$' 'WS-2210' '' '' $null 2 4096 300 $null 'computer' 515
    $objects["CN=S-1-5-11,CN=ForeignSecurityPrincipals,$base"] = [PSCustomObject]@{
        DN = "CN=S-1-5-11,CN=ForeignSecurityPrincipals,$base"; Class = 'foreignSecurityPrincipal'; Name = 'S-1-5-11'; Account = ''; DisplayName = ''
        EmployeeID = ''; Email = ''; Title = ''; Department = ''; ManagerDN = ''; Control = 0; LastLogon = $null; PasswordSet = $null; Expires = $null
        Created = $null; Spns = @(); OwnerDN = ''; DisabledOn = $null; Sid = 'S-1-5-11'; Description = ''; PrimaryGroupSid = ''; Members = @(); Owner = ''
    }

    & $addGroup 'ERP-Payments-Approve' 'Can approve vendor payments in the ERP' $null @('Cole, Dana', 'Finance-Leads', 'ERP-Admins', 'svc-erpsync') 'Reyes, Maria'
    & $addGroup 'Finance-Leads' 'Finance leadership' $null @('Reyes, Maria', 'Cole, Dana', 'AP-Team')
    & $addGroup 'AP-Team' 'Accounts payable' $null @('Nguyen, Tim', 'Brandt, Lena', 'Smith, Jordan', 'Lund, Freya', 'Finance-Leads')
    & $addGroup 'ERP-Admins' 'ERP administrators' $null @('Walsh, Peter', 'Garcia, Ana', 'gmsa-report') '' @('CN=Moreau\, Elise,OU=Staff,DC=legacy,DC=example')
    & $addGroup 'Payroll-Files-RW' 'Read and write on the payroll share' $null @('Baker, Holly', 'Marsh, Owen', 'Okafor, Chidi', 'Payroll-Temp') 'Baker, Holly'
    & $addGroup 'Vendor-Create' 'Can create new vendors in the ERP' $null @('Nguyen, Tim', 'Cole, Dana') 'Reyes, Maria'
    & $addGroup 'Global-Reports' 'Company-wide finance reports' $null @('Okafor, Chidi') 'Reyes, Maria' @('CN=Keller\, Jonas,OU=Staff,DC=emea,DC=corp,DC=example', 'CN=EMEA-Finance,OU=Groups,DC=emea,DC=corp,DC=example')
    & $addGroup 'Helpdesk' 'First-line support' $null @('Patel, Ravi') 'Ito, Kenji'
    & $addGroup 'Payroll-Temp' 'Temporary access from the 2024 migration' $null @('S-1-5-11')
    & $addGroup 'Domain Admins' 'Designated administrators of the domain' "$domainSid-512" @('Ito, Kenji', 'Walsh, Peter', 'Garcia, Ana', 'svc-sqlprod')
    & $addGroup 'Administrators' 'Built-in administrators' 'S-1-5-32-544' @('Domain Admins')
    & $addGroup 'Account Operators' '' 'S-1-5-32-548' @()
    & $addGroup 'Server Operators' '' 'S-1-5-32-549' @()
    & $addGroup 'Backup Operators' '' 'S-1-5-32-551' @('svc-backup')
    & $addGroup 'Printer-Admins' 'Manages the print servers' $null @('sa-print', 'svc-oldcrm') 'Ito, Kenji'
    & $addGroup 'Project-Falcon' '' $null @()
    & $addGroup 'Domain Computers' 'All computers in the domain' "$domainSid-515" @()
    & $addGroup 'Domain Users' 'All domain users' "$domainSid-513" @()

    # Details that make the service accounts worth auditing.
    $details = @{
        'svc-erpsync' = @{ Spns = @('HTTP/erp.corp.example') }
        'svc-sqlprod' = @{ Spns = @('MSSQLSvc/sql01.corp.example:1433', 'MSSQLSvc/sql01.corp.example'); PasswordDays = 1840 }
        'svc-backup'  = @{ Spns = @('backup/bkp01.corp.example'); PasswordDays = 730; Description = 'Nightly backup jobs' }
        'svc-oldcrm'  = @{ PasswordDays = 2600; Description = 'Old CRM connector' }
        'sa-print'    = @{ PasswordDays = 2900 }
    }
    foreach ($item in $objects.Values) {
        $item | Add-Member -NotePropertyMembers @{ Encryption = 0; DelegatesTo = @(); Groups = @() }
        if ($details.ContainsKey($item.Name)) {
            $more = $details[$item.Name]
            if ($more.Spns) { $item.Spns = $more.Spns }
            if ($more.Description) { $item.Description = $more.Description }
            if ($more.PasswordDays) { $item.PasswordSet = $now.AddDays(-$more.PasswordDays) }
        }
    }

    $byName = @{}
    foreach ($item in $objects.Values) { $byName[$item.Name] = $item.DN }
    foreach ($item in @($objects.Values | Where-Object { $_.Class -eq 'group' })) {
        if ($item.Owner) { $item.OwnerDN = $byName[$item.Owner] }
        $item.Members = @($item.Members) + @($item.MemberNames | Where-Object { $_ } | ForEach-Object { $byName[$_] })
    }
    Update-DemoMembership $objects
    $extra = 'company', 'telephoneNumber', 'extensionAttribute1'
    foreach ($item in $objects.Values) {
        $values = @{ company = ''; telephoneNumber = ''; extensionAttribute1 = '' }
        if ($item.EmployeeID) { $values = @{ company = 'Example Corp'; telephoneNumber = "202-555-0$($item.EmployeeID.Substring(2))"; extensionAttribute1 = "CC-$($item.Department.ToUpper())"; physicalDeliveryOfficeName = 'Head office' } }
        $item | Add-Member -NotePropertyName Extra -NotePropertyValue $values
    }
    $byName['Brandt, Lena'] | ForEach-Object { $objects[$_].DisabledOn = $now.AddDays(-188) }
    $staff = "OU=Staff,$base"
    @{
        Controller = 'DC01.corp.example'; Extra = $extra; Objects = $objects; DomainSid = $domainSid; Base = $base
        # Rights given out directly on parts of the directory, outside the admin groups.
        Rules = @(
            @{ Trustee = $objects[$byName['Helpdesk']].Sid; Right = 'ResetPassword'; Where = $staff }
            @{ Trustee = $objects[$byName['svc-oldcrm']].Sid; Right = 'Replicate'; Where = $base }
            @{ Trustee = $objects[$byName['Okafor, Chidi']].Sid; Right = 'EditMembers'; Where = "OU=Groups,$base" }
        )
        Settings = @{ MinLength = 8; Complexity = $true; Reversible = $false; Lockout = 0; MaxAge = 365; History = 12; KrbtgtDays = 1420; MachineQuota = 10; Level = 'Windows2016Domain'; Guest = $false; RecycleBin = $true; Laps = 62; OldControllers = @(); Trusts = @('legacy.example, both ways'); Gpp = @('Policies\{31B2F340}\Machine\Preferences\Groups\Groups.xml'); FineGrained = @('Admins: 16 characters') }
    }
}

function Find-DemoObject {
    param($Demo, [string]$Identity, [string]$Type)
    $found = @($Demo.Objects.Values | Where-Object {
            ($_.DN -eq $Identity -or $_.Account -eq $Identity -or $_.Sid -eq $Identity) -and (($_.Class -eq 'group') -eq ($Type -eq 'group'))
        })
    if (-not $found.Count) { throw "Cannot find a $Type called '$Identity' in the demo directory." }
    $found[0]
}

function Get-DemoGroup {
    param($Demo, [string]$Identity)
    Find-DemoObject -Demo $Demo -Identity $Identity -Type 'group' | Select-Object DN, Name, Sid, Description, Owner, OwnerDN, Members
}

function Get-DemoMember {
    param($Demo, $Group)
    $all = $Demo.Objects
    $all.Values | Where-Object { $Group.Members -contains $_.DN -or ($_.Class -ne 'group' -and $_.PrimaryGroupSid -eq $Group.Sid) } | Sort-Object Name
}

function Get-DemoUser {
    param($Demo, [string]$Identity)
    Find-DemoObject -Demo $Demo -Identity $Identity -Type 'user'
}

function Get-DemoParentGroup {
    param($Demo, [string]$DN, [switch]$Recurse)
    $seen = @{}
    $todo = New-Object System.Collections.Generic.Queue[string]
    $todo.Enqueue($DN)
    while ($todo.Count) {
        $current = $todo.Dequeue()
        foreach ($group in @($Demo.Objects.Values | Where-Object { $_.Class -eq 'group' -and $_.Members -contains $current })) {
            if ($seen.ContainsKey($group.DN)) { continue }
            $seen[$group.DN] = $group
            if ($Recurse) { $todo.Enqueue($group.DN) }
        }
    }
    $seen.Values | Select-Object DN, Name, Description, Owner
}

function Update-DemoMembership {
    param($Objects)
    foreach ($item in $Objects.Values) { $item.Groups = @() }
    foreach ($group in @($Objects.Values | Where-Object { $_.Class -eq 'group' })) {
        foreach ($dn in $group.Members) { if ($Objects.ContainsKey($dn)) { $Objects[$dn].Groups = @($Objects[$dn].Groups) + $group.DN } }
    }
}

function New-DemoForest {
    # Two domains that trust each other. A third, legacy.example, is known but cannot be reached.
    $now = [DateTime]::UtcNow
    $base = 'DC=emea,DC=corp,DC=example'
    $domainSid = 'S-1-5-21-1000000001-2000000002-4000000004'
    $objects = @{}
    $person = {
        param($Sam, $Name, $Title, $Dept, $Manager, $LastDays, $Control, $SetDays, $Spns, $Class)
        $id = 1100 + $objects.Count
        $ou = 'Staff'
        if ($Sam -like 'svc*') { $ou = 'Service Accounts' }
        $dn = "CN=$($Name.Replace(',', '\,')),OU=$ou,$base"
        $managerDN = ''
        if ($Manager) { $managerDN = "CN=$($Manager.Replace(',', '\,')),OU=Staff,$base" }
        $mail = ''; $employee = ''
        if ($ou -eq 'Staff') { $mail = "$Sam@emea.corp.example"; $employee = [string](52000 + $id) }
        $objects[$dn] = [PSCustomObject]@{
            DN = $dn; Class = $Class; Name = $Name; Account = $Sam; DisplayName = $Name; EmployeeID = $employee; Email = $mail; Title = $Title; Department = $Dept; ManagerDN = $managerDN; Control = $Control
            LastLogon = $now.AddDays(-$LastDays); PasswordSet = $now.AddDays(-$SetDays); Expires = $null; Created = $now.AddDays(-1300); Spns = @($Spns | Where-Object { $_ }); OwnerDN = ''; DisabledOn = $null; Sid = "$domainSid-$id"; Description = ''
            PrimaryGroupSid = "$domainSid-513"; LockedOut = $false; LastBadPassword = $null; Office = 'Berlin'; Changed = $now.AddDays(-9); Members = @(); Owner = ''; Encryption = 0; DelegatesTo = @(); Groups = @()
            Extra = @{ company = 'Example Corp Europe'; telephoneNumber = ''; extensionAttribute1 = "CC-$($Dept.ToUpper())"; physicalDeliveryOfficeName = 'Berlin' }
        }
    }
    $group = {
        param($Name, $Description, $Sid, $Names, $Owner)
        if (-not $Sid) { $Sid = "$domainSid-$(1100 + $objects.Count)" }
        $dn = "CN=$Name,OU=Groups,$base"
        $ownerDN = ''
        if ($Owner) { $ownerDN = "CN=$($Owner.Replace(',', '\,')),OU=Staff,$base" }
        $objects[$dn] = [PSCustomObject]@{
            DN = $dn; Class = 'group'; Name = $Name; Account = $Name; DisplayName = ''; EmployeeID = ''; Email = ''; Title = ''; Department = ''; ManagerDN = ''; Control = 0; LastLogon = $null; PasswordSet = $null; Expires = $null
            Created = $now.AddDays(-1200); Spns = @(); OwnerDN = $ownerDN; DisabledOn = $null; Sid = $Sid; Description = $Description; PrimaryGroupSid = ''; Owner = $Owner; Encryption = 0; DelegatesTo = @(); Groups = @()
            Members = @($Names | ForEach-Object { $wanted = $_; @($objects.Values | Where-Object { $_.Name -eq $wanted })[0].DN }); Extra = @{ company = ''; telephoneNumber = ''; extensionAttribute1 = '' }
        }
    }
    & $person 'jkeller' 'Keller, Jonas' 'Finance Manager' 'Finance' '' 1 512 40 $null 'user'
    & $person 'srossi' 'Rossi, Sofia' 'Accountant' 'Finance' 'Keller, Jonas' 3 512 60 $null 'user'
    & $person 'mdubois' 'Dubois, Marc' 'Accountant' 'Finance' 'Keller, Jonas' 201 512 230 $null 'user'
    & $person 'svc-emeasql' 'svc-emeasql' '' '' '' 1 66048 1100 'MSSQLSvc/sql11.emea.corp.example:1433' 'user'
    & $group 'EMEA-Finance' 'Finance team in Europe' $null @('Keller, Jonas', 'Rossi, Sofia', 'Dubois, Marc') 'Keller, Jonas'
    & $group 'Domain Admins' 'Designated administrators of the domain' "$domainSid-512" @('svc-emeasql') ''
    & $group 'Administrators' 'Built-in administrators' 'S-1-5-32-544' @('Domain Admins') ''
    foreach ($sid in 548, 549, 551) { & $group @{ 548 = 'Account Operators'; 549 = 'Server Operators'; 551 = 'Backup Operators' }[$sid] '' "S-1-5-32-$sid" @() '' }
    & $group 'Domain Users' 'All domain users' "$domainSid-513" @() ''
    Update-DemoMembership $objects
    @{
        'corp.example' = New-DemoDirectory
        'emea.corp.example' = @{
            Controller = 'DC11.emea.corp.example'; Extra = @('company', 'telephoneNumber', 'extensionAttribute1'); Objects = $objects; DomainSid = $domainSid; Base = $base; Rules = @()
            Settings = @{ MinLength = 14; Complexity = $true; Reversible = $false; Lockout = 10; MaxAge = 0; History = 24; KrbtgtDays = 95; MachineQuota = 0; Level = 'Windows2016Domain'; Guest = $false; RecycleBin = $true; Laps = 100; OldControllers = @(); Trusts = @(); Gpp = @(); FineGrained = @() }
        }
    }
}
