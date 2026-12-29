# Practises the lab without a domain: turns the lab's own data into a made-up directory, runs every audit
# on it, and checks the answer key. If this passes, the lab data, the answer key and the tool agree.

Describe 'Lab kit' {
    BeforeAll {
        $script:root = Split-Path $PSScriptRoot -Parent
        $script:lab = & (Join-Path $script:root 'lab/LabData.ps1')
        . (Join-Path $script:root 'lab/Lab.Common.ps1')
        Import-Module (Join-Path $script:root 'src/FyzAudit.psd1') -Force
        $data = $script:lab
        $now = [DateTime]::UtcNow
        $base = 'DC=corp,DC=test'
        $sid = 'S-1-5-21-1111111111-2222222222-3333333333'
        $objects = @{}
        $dns = @{}
        $blank = {
            param($DN, $Class, $Name, $Account, $Rid)
            [PSCustomObject]@{
                DN = $DN; Class = $Class; Name = $Name; Account = $Account; DisplayName = $Name; EmployeeID = ''; Email = ''; Title = ''; Department = ''; ManagerDN = ''; Control = 512; LastLogon = $null; PasswordSet = $null; Expires = $null; Created = $now.AddDays(-900)
                Spns = @(); OwnerDN = ''; DisabledOn = $null; Sid = $(if ($Rid) { "$sid-$Rid" } else { $Name }); Description = ''; PrimaryGroupSid = "$sid-513"; LockedOut = $false; LastBadPassword = $null; Office = ''; Changed = $now; Members = @(); Owner = ''
                Encryption = 0; DelegatesTo = @(); Groups = @(); Extra = @{ company = ''; telephoneNumber = ''; extensionAttribute1 = '' }
            }
        }
        $rid = 1100
        foreach ($user in $data.Users) {
            $rid++
            $dn = "CN=$($user.Name.Replace(',', '\,')),OU=$(if ($user.Service) { 'Service Accounts' } else { 'Staff' }),OU=FyzLab,$base"
            $dns[$user.Sam] = $dn
            $item = & $blank $dn 'user' $user.Name $user.Sam $rid
            $item.Created = $now.AddDays(-$user.Created)
            $item.PasswordSet = $now.AddDays(-$(if ($user.Password) { $user.Password } else { $user.Created }))
            if ($user.SignIn) { $item.LastLogon = $now.AddDays(-$user.SignIn) }
            if ($user.Expired) { $item.Expires = $now.AddDays(-$user.Expired) }
            if ($user.Disabled) { $item.Control = $item.Control -bor 2; $item.DisabledOn = $now.AddDays(-$user.Disabled) }
            foreach ($bit in @('NeverExpires', 0x10000), @('NoPreauth', 0x400000), @('Reversible', 0x80), @('NoPassword', 0x20)) { if ($user[$bit[0]]) { $item.Control = $item.Control -bor $bit[1] } }
            if ($user.Delegation -eq 'Any') { $item.Control = $item.Control -bor 0x80000 } elseif ($user.Delegation) { $item.Control = $item.Control -bor 0x1000000 }
            if ($user.Encryption) { $item.Encryption = $user.Encryption }
            if ($user.Spn) { $item.Spns = @($user.Spn) }
            if ($user.Manager) { $item.ManagerDN = $dns[$user.Manager] }
            if (-not $user.Service) { $item.Title = $user.Title; $item.Department = $user.Dept; $item.Email = "$($user.Sam)@corp.test"; $item.EmployeeID = Get-LabEmployeeId $data $user.Sam }
            $objects[$dn] = $item
        }
        foreach ($computer in $data.Computers) { $rid++; $dn = "CN=$($computer.Name),OU=Computers,OU=FyzLab,$base"; $objects[$dn] = & $blank $dn 'computer' $computer.Name "$($computer.Name)$" $rid; $objects[$dn].Created = $now.AddDays(-$computer.Created); $objects[$dn].Control = 4096 }
        $dn = "CN=$($data.Gmsa),OU=Service Accounts,OU=FyzLab,$base"; $dns[$data.Gmsa] = $dn
        $objects[$dn] = & $blank $dn 'msDS-GroupManagedServiceAccount' $data.Gmsa "$($data.Gmsa)$" 1099; $objects[$dn].Created = $now; $objects[$dn].Control = 4096
        foreach ($known in 'S-1-5-11', 'S-1-5-4') { $dn = "CN=$known,CN=ForeignSecurityPrincipals,$base"; $dns[$known] = $dn; $objects[$dn] = & $blank $dn 'foreignSecurityPrincipal' $known '' 0; $objects[$dn].DisplayName = '' }
        $sets = @($data.Groups) + @(@(@('Domain Admins', "$sid-512"), @('Administrators', 'S-1-5-32-544'), @('Account Operators', 'S-1-5-32-548'), @('Server Operators', 'S-1-5-32-549'), @('Backup Operators', 'S-1-5-32-551'), @('Domain Users', "$sid-513")) | ForEach-Object { @{ Name = $_[0]; Sid = $_[1]; Members = @($data.Admins[$_[0]]) } })
        foreach ($group in $sets) { $rid++; $dn = "CN=$($group.Name),OU=Groups,OU=FyzLab,$base"; $dns[$group.Name] = $dn; $objects[$dn] = & $blank $dn 'group' $group.Name $group.Name $rid; $objects[$dn].Control = 0; $objects[$dn].Description = [string]$group.Description; if ($group.Sid) { $objects[$dn].Sid = $group.Sid } }
        foreach ($group in $sets) { $item = $objects[$dns[$group.Name]]; $item.Members = @($group.Members | Where-Object { $_ } | ForEach-Object { $dns[$_] }); if ($group.Owner) { $item.OwnerDN = $dns[$group.Owner]; $item.Owner = $objects[$dns[$group.Owner]].Name } }
        $objects[$dns['Administrators']].Members = @($dns['Domain Admins'])
        & (Get-Module FyzAudit) { param($o) Update-DemoMembership $o } $objects
        $rules = @($data.Rights | ForEach-Object { @{ Trustee = $objects[$dns[$_.Who]].Sid; Right = $_.Right; Where = $(if ($_.Where -eq 'Root') { $base } else { "OU=$($_.Where),OU=FyzLab,$base" }) } })
        $script:state = @{ 'corp.test' = @{
                Controller = 'DC01.corp.test'; Extra = @('company', 'telephoneNumber', 'extensionAttribute1'); Objects = $objects; DomainSid = $sid; Base = $base; Rules = $rules
                Settings = @{ MinLength = 8; Complexity = $true; Reversible = $false; Lockout = 0; MaxAge = 0; History = 3; KrbtgtDays = 900; MachineQuota = 10; Level = 'Windows2016Domain'; Guest = $false; RecycleBin = $false; Laps = 0; OldControllers = @(); Trusts = @(); Gpp = @('Groups.xml'); FineGrained = @('Admins: 16 characters') }
            }
        }
        $script:out = Join-Path ([IO.Path]::GetTempPath()) ('lab-' + [Guid]::NewGuid())
        $script:results = @(& (Join-Path $script:root 'lab/4-Check-FyzAudit.ps1') -ToolPath $script:root -OutputPath $script:out -Practice $script:state 6>$null)
    }
    AfterAll { Remove-Item $script:out -Recurse -Force -ErrorAction SilentlyContinue }

    It 'finds everything in the answer key and flags nothing it should not' {
        $script:results.Count | Should -BeGreaterThan 80
        @($script:results | Where-Object { $_.Result -ne 'Pass' } | ForEach-Object { "$($_.Audit): $($_.Test). $($_.Note)" }) -join "`n" | Should -Be ''
    }
    It 'plants every kind of account and group finding the tool knows' {
        $planned = @($script:lab.Expect | ForEach-Object { $_.Find } | Where-Object { $_ } | Select-Object -Unique)
        $known = & (Get-Module FyzAudit) { @($script:FlagNames.Keys) }
        # DetailsHidden shows only to people without enough rights, so the lab's admin never sees it.
        @($known | Where-Object { $planned -notcontains $_ -and $_ -ne 'DetailsHidden' }) -join ', ' | Should -Be ''
    }
    It 'names only people and groups that exist' {
        $all = @($script:lab.Users | ForEach-Object { $_.Sam }) + @($script:lab.Groups | ForEach-Object { $_.Name }) + $script:lab.Gmsa + 'S-1-5-11' + 'S-1-5-4'
        foreach ($name in @($script:lab.Groups | ForEach-Object { $_.Members }) + @($script:lab.Admins.Values | ForEach-Object { $_ }) + @($script:lab.Rights | ForEach-Object { $_.Who }) + @($script:lab.Users | ForEach-Object { $_.Manager } | Where-Object { $_ })) { $all -contains $name | Should -Be $true -Because $name }
    }
    It 'writes test files the tool can read' {
        Export-LabFile $script:lab $script:out
        @(Import-LeaverList -Path (Join-Path $script:out 'files/leavers.csv')).Count | Should -Be 5
        { Import-LeaverList -Path (Join-Path $script:out 'files/leavers-unclear-dates.csv') } | Should -Throw
        { Import-LeaverList -Path (Join-Path $script:out 'files/leavers-no-id.csv') } | Should -Throw
    }
    It 'refuses a lab password that Windows would refuse' {
        . (Join-Path $script:root 'lab/Lab.Common.ps1')
        $global:LabTyped = 'Capitol-Hill-2026'
        function Read-Host { ConvertTo-SecureString $global:LabTyped -AsPlainText -Force }
        { Read-LabPassword (& (Join-Path $script:root 'lab/LabData.ps1')) } | Should -Throw
        $global:LabTyped = 'Zephyr-Quill-2026'
        { Read-LabPassword (& (Join-Path $script:root 'lab/LabData.ps1')) } | Should -Not -Throw
        Remove-Variable -Name LabTyped -Scope Global
    }

    It 'says so when the account cannot see password policies or disable dates' {
        $limited = $script:state['corp.test']
        $dates = @{}
        foreach ($item in $limited.Objects.Values) { if ($item.DisabledOn) { $dates[$item.DN] = $item.DisabledOn; $item.DisabledOn = $null } }
        $limited.Settings.FineGrainedHidden = $true
        try {
            $null = Connect-AuditDirectory -Demo -Server 'corp.test' -DemoState $script:state
            $folder = Join-Path $script:out 'limited'
            $people = @([PSCustomObject]@{ Id = '99999'; Name = 'Brandt, Lena'; Left = [DateTime]::UtcNow.AddDays(-200) }, [PSCustomObject]@{ Id = (Get-LabEmployeeId $script:lab 'lbrandt'); Name = 'Brandt, Lena'; Left = [DateTime]::UtcNow.AddDays(-200) })
            (New-AuditPackage -Type Leaver -Leaver $people -OutputPath $folder).Result | Should -Be 'Incomplete'
            $package = New-AuditPackage -Type Domain -OutputPath $folder
            Get-Content (Join-Path $package.Folder 'results.csv') -Raw | Should -Match 'Not visible to your account'
        }
        finally {
            foreach ($name in $dates.Keys) { $limited.Objects[$name].DisabledOn = $dates[$name] }
            $limited.Settings.Remove('FineGrainedHidden')
        }
    }

    It 'knows both rights that let someone change group members' {
        foreach ($id in 'bf9679c0-0de6-11d0-a285-00aa003049e2', 'bc0ac240-79a9-11d0-9020-00c04fc2d4cf') { & (Get-Module FyzAudit) { param($i) ConvertTo-RightName -Mask 0x20 -ObjectType $i -AtRoot $false } $id | Should -Be 'EditMembers' }
    }

    It 'uses only AD commands and options that exist' -Skip:(-not (Get-Module -ListAvailable ActiveDirectory)) {
        Import-Module ActiveDirectory
        $problems = @(foreach ($file in Get-ChildItem (Join-Path $script:root 'lab') -Filter '*.ps1') {
                $tree = [Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$null)
                foreach ($call in $tree.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true)) {
                    $name = $call.GetCommandName()
                    if ($name -notmatch '^[A-Z][a-z]+-(AD|Kds)') { continue }
                    # The commands that make a domain exist only on a server that has the AD role.
                    if ($name -like '*-ADDS*' -and -not (Get-Module -ListAvailable ADDSDeployment)) { continue }
                    $command = Get-Command $name -ErrorAction SilentlyContinue
                    if (-not $command) { "$($file.Name): $name"; continue }
                    foreach ($option in $call.CommandElements | Where-Object { $_ -is [Management.Automation.Language.CommandParameterAst] }) { if (-not $command.Parameters.ContainsKey($option.ParameterName)) { "$($file.Name): $name -$($option.ParameterName)" } }
                }
            })
        $problems -join '; ' | Should -Be ''
    }
}
