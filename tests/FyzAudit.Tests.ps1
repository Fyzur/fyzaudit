# Works with Pester 4 and 5. No domain needed.

Describe 'FyzAudit' {
    BeforeAll {
        $script:root = Split-Path $PSScriptRoot -Parent
        Import-Module (Join-Path $script:root 'src/FyzAudit.psd1') -Force
        $null = Connect-AuditDirectory -Demo
        $script:out = Join-Path ([IO.Path]::GetTempPath()) ('adaudit-' + [Guid]::NewGuid())
        $script:package = New-AuditPackage -Group 'ERP-Payments-Approve', 'Payroll-Files-RW' -OutputPath $script:out
        $script:rows = @(Import-Csv (Join-Path $script:package.Folder 'results.csv'))
        function Find-Row($Account) { $script:rows | Where-Object { $_.Account -eq $Account } | Select-Object -First 1 }
    }
    AfterAll { Remove-Item $script:out -Recurse -Force -ErrorAction SilentlyContinue }

    Context 'Bugs from the first version stay fixed' {
        It 'keeps names that contain a comma whole' {
            InModuleScope FyzAudit { Get-NameFromDN 'CN=Rahman\, Fyzur,OU=Users,DC=arnob,DC=local' | Should -Be 'Rahman, Fyzur' }
        }
        It 'decodes hex escapes at the end and in the middle of a name' {
            InModuleScope FyzAudit {
                Get-NameFromDN 'CN=A\2C,DC=x' | Should -Be 'A,'
                Get-NameFromDN 'CN=Jos\C3\A9 P,DC=x' | Should -Be ('Jos' + [char]0xE9 + ' P')
            }
        }
        It 'finds a member whose CN is not their account name' {
            (Test-GroupAccess -Group 'ERP-Payments-Approve' -User 'dcole').IsMember | Should -Be $true
        }
        It 'finds a member through nested groups' {
            $check = Test-GroupAccess -Group 'ERP-Payments-Approve' -User 'tnguyen'
            $check.IsMember | Should -Be $true
            $check.Access | Should -Be 'Nested'
        }
        It 'says no when the user has no access' {
            (Test-GroupAccess -Group 'ERP-Payments-Approve' -User 'rpatel').IsMember | Should -Be $false
        }
        It 'includes the primary group' {
            @(Get-UserGroupAccess -User 'rpatel' | Where-Object { $_.Group -eq 'Domain Users' })[0].Access | Should -Be 'Primary group'
        }
    }

    Context 'Who has access' {
        It 'lists every expected account once for the payments group' {
            $accounts = @($script:rows | Where-Object { $_.Group -eq 'ERP-Payments-Approve' } | ForEach-Object { $_.Name } | Sort-Object)
            $accounts -join ';' | Should -Be 'Brandt, Lena;Cole, Dana;Garcia, Ana;gmsa-report;Lund, Freya;Moreau, Elise;Nguyen, Tim;Reyes, Maria;Smith, Jordan;svc-erpsync;Walsh, Peter'
        }
        It 'shows the path that gives access' {
            (Find-Row 'tnguyen').AccessPath | Should -Be 'ERP-Payments-Approve > Finance-Leads > AP-Team'
        }
        It 'shows both ways in when there are two' { (Find-Row 'dcole').Access | Should -Be 'Direct and nested' }
        It 'survives groups nested in a loop and reports it' {
            @($script:package.Warnings | Where-Object { $_ -like '*nested in a loop*' }).Count | Should -BeGreaterThan 0
        }
        It 'counts accounts that are only in a group as their primary group' {
            $people = @(Get-GroupAccess 'Domain Users')
            @($people | Where-Object { $_.Account -eq 'rpatel' }).Count | Should -Be 1
        }
    }

    Context 'Flags' {
        It 'flags <Account> with <Code>' -TestCases @(
            @{ Account = 'lbrandt'; Code = 'Disabled'; Level = 'High' }
            @{ Account = 'jsmith'; Code = 'Expired'; Level = 'High' }
            @{ Account = 'agarcia'; Code = 'Stale'; Level = 'High' }
            @{ Account = 'pwalsh'; Code = 'Privileged'; Level = 'High' }
            @{ Account = 'unused1'; Code = 'NeverSignedIn'; Level = 'Review' }
            @{ Account = 'svc-erpsync'; Code = 'NoOwner'; Level = 'Review' }
        ) {
            param($Account, $Code, $Level)
            $row = Find-Row $Account
            @($row.FlagCodes -split '; ') -contains $Code | Should -Be $true
            $row.Level | Should -Be $Level
        }
        It 'does not flag a new account that has not signed in yet' { (Find-Row 'newhire').Level | Should -Be 'OK' }
        It 'flags a group open to every signed-in user' {
            @($script:rows | Where-Object { $_.Name -eq 'Authenticated Users' })[0].Level | Should -Be 'High'
        }
    }

    Context 'Completeness is honest' {
        It 'lists a member it could not read, and marks the package incomplete' {
            $script:package.Result | Should -Be 'Incomplete'
            @($script:rows | Where-Object { $_.Name -eq 'Moreau, Elise' })[0].FlagCodes | Should -Be 'NotReadable'
        }
        It 'marks a clean group complete' {
            (New-AuditPackage -Group 'Payroll-Files-RW' -OutputPath $script:out).Result | Should -Be 'Complete'
        }
        It 'keeps a group that does not exist in the package as a failure' {
            $result = New-AuditPackage -Group 'Payroll-Files-RW', 'No-Such-Group' -OutputPath $script:out
            $result.Result | Should -Be 'Incomplete'
            @(Import-Csv (Join-Path $result.Folder 'completeness.csv') | Where-Object { $_.Group -eq 'No-Such-Group' })[0].Result | Should -Be 'Failed'
        }
    }

    Context 'Evidence' {
        It 'passes its own check when nothing changed' {
            $check = @(Test-AuditPackage -Path $script:package.Folder -ManifestHash $script:package.ManifestHash)
            $check.Count | Should -Be 7
            @($check | Where-Object { $_.Result -ne 'Unchanged' }).Count | Should -Be 0
        }
        It 'notices an edited file and an edited manifest' {
            $copy = Join-Path $script:out 'copy'
            Copy-Item $script:package.Folder $copy -Recurse
            Add-Content (Join-Path $copy 'results.csv') 'x'
            Add-Content (Join-Path $copy 'manifest.json') ' '
            $check = @(Test-AuditPackage -Path $copy -ManifestHash $script:package.ManifestHash)
            @($check | Where-Object { $_.Result -eq 'Changed' } | ForEach-Object { $_.File }) -join ',' | Should -Be 'manifest.json,results.csv'
        }
        It 'writes lists as lists, which Windows PowerShell can get wrong' {
            $manifest = [IO.File]::ReadAllText((Join-Path $script:package.Folder 'manifest.json'))
            $manifest | Should -Not -Match '"Count"\s*:'
            @(($manifest | ConvertFrom-Json).groups).Count | Should -Be 2
        }
        It 'stops spreadsheet formulas and quotes from breaking out of the CSV' {
            InModuleScope FyzAudit {
                ConvertTo-SafeCell '=HYPERLINK("x")' | Should -Be "'=HYPERLINK(`"x`")"
                ConvertTo-SafeCell 'Cole, Dana' | Should -Be 'Cole, Dana'
            }
        }
        It 'stops text from AD closing the script block in the report' {
            $file = Join-Path $script:out 'evil.html'
            & (Get-Module FyzAudit) { param($file) Write-ReviewReport -Data @{ x = '</script><img src=x>' } -Path $file } $file
            [IO.File]::ReadAllText($file).Contains('</script><img') | Should -Be $false
        }
    }

    Context 'Talking to real AD commands' {
        # Stand-ins for the AD module, returning objects shaped like the real ones.
        It 'builds the right filter, reads values and pins the server' {
            InModuleScope FyzAudit {
                function Get-ADGroup { param($Server, $Identity, $Properties, $SearchBase, $LDAPFilter)
                    $null = $Properties, $SearchBase, $LDAPFilter
                    if ($Server -ne 'dc1') { throw 'wrong server' }
                    [PSCustomObject]@{ DistinguishedName = 'CN=App (Prod)\, EU,DC=x'; SamAccountName = $Identity; SID = 'S-1-5-21-1-2-3-1500'; Description = 'd'; ManagedBy = ''; member = @('CN=A,DC=x', 'CN=Gone,DC=other') } }
                function Get-ADObject { param($Server, $SearchBase, $LDAPFilter, $Properties)
                    $null = $Server, $SearchBase, $Properties
                    $script:seenFilter = $LDAPFilter
                    [PSCustomObject]@{ DistinguishedName = 'CN=A,DC=x'; ObjectClass = 'user'; Name = 'A'; sAMAccountName = 'a'; userAccountControl = 514; lastLogonTimestamp = 133000000000000000; accountExpires = 9223372036854775807; pwdLastSet = 0 } }
                $context = @{ Demo = $null; Server = 'dc1'; SearchBase = 'DC=x'; Cache = @{}; Queries = New-Object System.Collections.Generic.List[object] }
                $access = Resolve-GroupAccess -Context $context -Identity 'App'
                $script:seenFilter | Should -Be '(|(memberOf=CN=App \28Prod\29\5c, EU,DC=x)(primaryGroupID=1500))'
                $access.Rows.Count | Should -Be 2
                $access.Rows[0].Person.LastLogon.Year | Should -Be 2022
                $access.Rows[0].Person.Expires | Should -Be $null
                $access.Rows[1].Person.Class | Should -Be 'unresolved'
                $access.Checks[0].NotReadable | Should -Be 1
            }
        }
        It 'stays fast when many groups are nested in each other' {
            InModuleScope FyzAudit {
                # 8 layers of 6 groups, each holding the whole next layer: over a million paths.
                function Get-DirectoryGroup { param($Context, $Identity) $null = $Context
                    [PSCustomObject]@{ DN = $Identity; Name = $Identity; Sid = 'S-1-1'; Description = ''; Owner = ''; Members = @(Get-Layer $Identity) } }
                function Get-DirectoryMember { param($Context, $Group) $null = $Context
                    Get-Layer $Group.DN | ForEach-Object { $class = 'group'; if ($_ -like 'u*') { $class = 'user' }; [PSCustomObject]@{ DN = $_; Class = $class; Name = $_; Account = $_; Description = '' } } }
                function Get-Layer($Name) {
                    $level = 1 + [int]($Name -split '-')[1]
                    if ($level -gt 8) { return "u-$Name" }
                    0..5 | ForEach-Object { "g-$level-$_" } }
                $timer = [Diagnostics.Stopwatch]::StartNew()
                $access = Resolve-GroupAccess -Context @{ Cache = @{}; Queries = $null } -Identity 'g-0-0'
                $access.Rows.Count | Should -Be 6
                $access.Checks.Count | Should -Be 49
                $timer.Elapsed.TotalSeconds | Should -BeLessThan 30
            }
        }
    }

    Context 'Choosing properties' {
        It 'leaves out what was not chosen and adds extra attributes' {
            $result = New-AuditPackage -Group 'ERP-Admins' -OutputPath $script:out -Property Title -ExtraProperty company -Title 'Q4 review'
            $row = @(Import-Csv (Join-Path $result.Folder 'results.csv') | Where-Object { $_.Account -eq 'agarcia' })[0]
            $row.Title | Should -Be 'Database Administrator'
            $row.company | Should -Be 'Example Corp'
            @($row.PSObject.Properties.Name) -contains 'Email' | Should -Be $false
            # The report must not carry the hidden value either.
            [IO.File]::ReadAllText((Join-Path $result.Folder 'report.html')).Contains('agarcia@corp.example') | Should -Be $false
        }
        It 'refuses <Name>' -TestCases @(@{ Name = 'ms-Mcs-AdmPwd' }, @{ Name = 'msLAPS-Password' }, @{ Name = 'unicodePwd' }, @{ Name = 'msFVE-RecoveryPassword' }, @{ Name = 'a)(b=*' }, @{ Name = 'nosuchthing' }) {
            param($Name)
            { New-AuditPackage -Group 'ERP-Admins' -OutputPath $script:out -ExtraProperty $Name } | Should -Throw
        }
    }

    Context 'Desktop window' {
        BeforeAll {
            $script:app = [PowerShell]::Create()
            $null = $script:app.AddScript({ param($Module, $Out) Import-Module $Module; Start-AuditApp -NoWindow -OutputPath $Out }).AddArgument((Join-Path $script:root 'src/FyzAudit.psd1')).AddArgument($script:out)
            $script:appHandle = $script:app.BeginInvoke()
            $timer = [Diagnostics.Stopwatch]::StartNew()
            while (-not $script:app.Streams.Information.Count -and $timer.Elapsed.TotalSeconds -lt 30) { Start-Sleep -Milliseconds 100 }
            $script:address = [string]$script:app.Streams.Information[0].MessageData
            $script:site = $script:address -replace '/\?key=.*', ''
            $script:headers = @{ 'X-App-Key' = $script:address -replace '^.*key=', '' }
            function Send-Action($Action, $Body = @{}) {
                Invoke-RestMethod "$script:site/api/$Action" -Method Post -Headers $script:headers -Body (ConvertTo-Json $Body) -ContentType 'application/json'
            }
        }
        AfterAll { try { $null = Send-Action 'quit' } catch { $null = $_ }; $script:app.Dispose() }

        It 'opens with the key and refuses without it' {
            (Invoke-WebRequest $script:address -UseBasicParsing).Content | Should -Match 'New audit'
            { Invoke-WebRequest "$script:site/" -UseBasicParsing } | Should -Throw
            { Invoke-RestMethod "$script:site/api/status" -Method Post -Body '{}' -Headers @{ 'X-App-Key' = 'wrong' } } | Should -Throw
        }
        It 'connects, finds groups, audits two at once and serves the report' {
            (Send-Action 'connect' @{ demo = $true }).domain | Should -Be 'corp.example'
            @((Send-Action 'search' @{ text = 'payroll'; kind = 'group' }).found).Count | Should -Be 2
            $null = Send-Action 'run' @{ type = 'Group'; names = @('ERP-Admins', 'Payroll-Files-RW'); properties = @('Title'); extra = @(); title = 'Test'; staleDays = 90; passwordDays = 365; prefixes = @('svc'); outputPath = $script:out }
            $timer = [Diagnostics.Stopwatch]::StartNew()
            do { Start-Sleep -Milliseconds 200; $status = Send-Action 'status' } while ($status.state -eq 'running' -and $timer.Elapsed.TotalSeconds -lt 60)
            $status.state | Should -Be 'done'
            (Invoke-WebRequest "$script:site/report/$($status.id)" -UseBasicParsing).Content | Should -Match 'Payroll-Files-RW'
            @((Send-Action 'library' @{ outputPath = $script:out }).audits | Where-Object { $_.title -eq 'Test' }).Count | Should -Be 1
        }
        It 'refuses changes in read-only mode' {
            InModuleScope FyzAudit {
                $session = New-AppSession -Server '' -Demo $true -OutputPath 'x' -ReadOnly $true
                { Invoke-AppAction -Session $session -Action 'plan' -Body @{ items = @() } } | Should -Throw
                { Invoke-AppAction -Session $session -Action 'apply' -Body @{ id = 'x' } } | Should -Throw
            }
        }
        It 'refuses to serve anything but a known report' {
            { Invoke-WebRequest "$script:site/report/$('0' * 32)" -UseBasicParsing } | Should -Throw
        }
    }

    Context 'Every audit type' {
        It '<Type> finds the right accounts' -TestCases @(
            @{ Type = 'Service'; Names = 'sa-print;svc-backup;svc-sqlprod;svc-erpsync;svc-oldcrm;gmsa-report' }
            @{ Type = 'Admin'; Names = 'Garcia, Ana;svc-backup;svc-sqlprod;Walsh, Peter;Ito, Kenji' }
            @{ Type = 'Inactive'; Names = 'Garcia, Ana;Marsh, Owen;svc-oldcrm' }
            @{ Type = 'Disabled'; Names = 'Brandt, Lena;sa-print' }
        ) {
            param($Type, $Names)
            $result = New-AuditPackage -Type $Type -OutputPath $script:out
            $found = @(Import-Csv (Join-Path $result.Folder 'results.csv') | ForEach-Object { $_.Name } | Sort-Object -Unique)
            $found -join ';' | Should -Be (@($Names -split ';' | Sort-Object) -join ';')
        }
        It 'explains the risks of a service account' {
            $result = New-AuditPackage -Type Service -OutputPath $script:out
            $rows = @(Import-Csv (Join-Path $result.Folder 'results.csv'))
            $sql = @($rows | Where-Object { $_.Name -eq 'svc-sqlprod' })[0]
            $sql.FlagCodes | Should -Be 'Privileged; OldPassword; PasswordNeverExpires; NoOwner'
            $sql.Services | Should -Be 'MSSQLSvc on sql01.corp.example'
            $sql.Reasons | Should -Match 'Kerberoasting'
            @($rows | Where-Object { $_.Name -eq 'svc-backup' })[0].FlagCodes | Should -Match 'UnconstrainedDelegation'
        }
        It 'lists every group of a user, matching the domain controller' {
            $result = New-AuditPackage -Type User -User 'pwalsh' -OutputPath $script:out
            $result.Result | Should -Be 'Complete'
            $rows = @(Import-Csv (Join-Path $result.Folder 'results.csv'))
            @($rows | ForEach-Object { $_.Group } | Sort-Object) -join ';' | Should -Be 'Administrators;Domain Admins;Domain Users;ERP-Admins;ERP-Payments-Approve'
            @($rows | Where-Object { $_.Group -eq 'ERP-Payments-Approve' })[0].AccessPath | Should -Be 'ERP-Payments-Approve > ERP-Admins'
        }
        It 'finds empty groups without an owner' {
            $result = New-AuditPackage -Type GroupHealth -OutputPath $script:out
            @(Import-Csv (Join-Path $result.Folder 'results.csv') | Where-Object { $_.FlagCodes -match 'EmptyGroup' }).Name | Should -Be 'Project-Falcon'
        }
        It 'refuses an OU outside the domain' {
            { New-AuditPackage -Type Service -SearchBase 'OU=x,DC=other' -OutputPath $script:out } | Should -Throw
        }
        It 'escapes service name beginnings' {
            InModuleScope FyzAudit { 'svcXapp' -match (ConvertTo-ServicePattern 'svc.') | Should -Be $false }
        }
    }

    Context 'Look up' {
        BeforeAll {
            $null = Connect-AuditDirectory -Demo
            function Get-Set($Lookup, $Id) { @($Lookup.sets | Where-Object { $_.id -eq $Id })[0] }
        }
        It 'gives details, groups and managers for several users' {
            $found = Get-DirectoryLookup -User 'pwalsh', 'agarcia', 'tnguyen' -ExtraProperty extensionAttribute1
            $people = (Get-Set $found 'people').rows
            $people.Count | Should -Be 3
            $people[0].ManagerEmail | Should -Be 'kito@corp.example'
            $people[0].x_extensionAttribute1 | Should -Be 'CC-IT'
            $groups = @((Get-Set $found 'groups').rows)
            @($groups | Where-Object { $_.Account -eq 'pwalsh' }).Count | Should -Be 5
            @($groups | Where-Object { $_.Group -eq 'Domain Admins' })[0].Shared | Should -Be '2 of 3'
            $managers = @((Get-Set $found 'managers').rows)
            $managers[0].Team | Should -Be 'Garcia, Ana; Walsh, Peter'
        }
        It 'lists the members of several groups, and says when a list is not complete' {
            $found = Get-DirectoryLookup -Group 'ERP-Payments-Approve', 'Payroll-Files-RW'
            @((Get-Set $found 'members').rows).Count | Should -Be 15
            @((Get-Set $found 'members').rows | Where-Object { $_.Account -eq 'dcole' })[0].ManagerEmail | Should -Be 'mreyes@corp.example'
            @((Get-Set $found 'summary').rows | ForEach-Object { $_.Complete }) -join ',' | Should -Be 'No,Yes'
            @($found.problems).Count | Should -Be 1
        }
        It 'keeps going when one name is wrong' {
            $found = Get-DirectoryLookup -User 'pwalsh', 'nobody'
            @((Get-Set $found 'people').rows).Count | Should -Be 1
            $found.problems[0] | Should -Match 'nobody'
        }
        It 'refuses attributes that hold secrets' { { Get-DirectoryLookup -User 'pwalsh' -ExtraProperty 'ms-Mcs-AdmPwd' } | Should -Throw }
        It 'exports only the picked rows and columns, and records it' {
            $folder = Join-Path $script:out 'lookups'
            $found = Get-DirectoryLookup -User 'pwalsh', 'agarcia'
            $file = & (Get-Module FyzAudit) { param($found, $folder) Export-DirectoryLookup -Context $script:Context -Lookup $found -Format 'csv' -Folder $folder -Choices @(@{ id = 'people'; columns = @('Account', 'Email'); rows = @(1) }) } $found $folder
            $rows = @(Import-Csv $file)
            $rows.Count | Should -Be 1
            $rows[0].Account | Should -Be 'agarcia'
            @($rows[0].PSObject.Properties.Name) -join ',' | Should -Be 'Account,Email'
            (Get-AuditHistory $folder).Records[0].Type | Should -Be 'Export'
        }
        It 'asks AD for managers in batches' {
            InModuleScope FyzAudit {
                $script:asked = New-Object System.Collections.Generic.List[string]
                function Get-ADObject { param($Server, $SearchBase, $LDAPFilter, $Properties) $null = $Server, $SearchBase, $Properties; $script:asked.Add($LDAPFilter) }
                $null = Get-DirectoryAccountSet -Context @{ Demo = $null; Server = 'dc1'; SearchBase = 'DC=x' } -DN @(1..41 | ForEach-Object { "CN=u$_,DC=x" })
                $script:asked.Count | Should -Be 2
                $script:asked[1] | Should -Be '(|(distinguishedName=CN=u41,DC=x))'
            }
        }
    }

    Context 'Excel' {
        It 'writes a readable workbook with a decision list, and stores formulas as text' {
            $file = Join-Path $script:out 'x.xlsx'
            & (Get-Module FyzAudit) { param($file) Export-AuditWorkbook -Path $file -Sheets @(@{ Name = 'A'; Decide = $true; Columns = @(@{ Key = 'Name'; Label = 'Name'; Width = 9 }, @{ Key = 'Decision'; Label = 'Decision'; Width = 9 }); Rows = @([PSCustomObject]@{ Name = "=1+1 <b>&$([char]7)"; Decision = '' }) }) } $file
            Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
            $zip = [IO.Compression.ZipFile]::OpenRead($file)
            try {
                foreach ($entry in $zip.Entries) { $reader = New-Object IO.StreamReader($entry.Open()); $xml = [xml]$reader.ReadToEnd(); $reader.Dispose(); if ($entry.Name -eq 'sheet1.xml') { $sheet = $xml } }
            }
            finally { $zip.Dispose() }
            $sheet.worksheet.sheetData.row[1].c[0].is.t.InnerText | Should -Be '=1+1 <b>&'
            @($sheet.GetElementsByTagName('f')).Count | Should -Be 0
            $sheet.worksheet.dataValidations.dataValidation.sqref | Should -Be 'B2:B2'
        }
    }

    Context 'Changing access' {
        BeforeAll {
            $script:log = Join-Path $script:out 'changes'
            $null = Connect-AuditDirectory -Demo
            function Get-DN($Name) { & (Get-Module FyzAudit) { param($Name) @($script:Context.Demo.Objects.Values | Where-Object { $_.Name -eq $Name })[0].DN } $Name }
            function Get-Plan($Items) { @(& (Get-Module FyzAudit) { param($Items) New-ChangePlan -Context $script:Context -Items $Items } $Items) }
            function Invoke-Plan($Plan, $Reason = 'CHG1') { @(& (Get-Module FyzAudit) { param($Plan, $Reason, $Log) Invoke-ChangePlan -Context $script:Context -Plans $Plan -Reason $Reason -HistoryFolder $Log } $Plan $Reason $script:log) }
        }
        It 'removes a member, records it, and puts it back' {
            $item = @{ Action = 'Remove'; DN = Get-DN 'Brandt, Lena'; GroupDN = Get-DN 'AP-Team' }
            $plan = Get-Plan @($item)
            $plan[0].State | Should -Be 'Ready'
            (Test-GroupAccess 'AP-Team' 'lbrandt').IsMember | Should -Be $true
            (Invoke-Plan $plan)[0].Result | Should -Be 'Done'
            (Test-GroupAccess 'AP-Team' 'lbrandt').IsMember | Should -Be $false
            (Get-Plan @($item))[0].State | Should -Be 'Skip'
            $history = Get-AuditHistory $script:log
            $history.Records[0].Summary | Should -Be 'Removed Brandt, Lena from AP-Team'
            $history.Records[0].Detail.Reason | Should -Be 'CHG1'
            $item.Action = 'Add'
            (Invoke-Plan (Get-Plan @($item)))[0].Result | Should -Be 'Done'
            (Test-GroupAccess 'AP-Team' 'lbrandt').IsMember | Should -Be $true
        }
        It 'disables and enables an account, and warns about service accounts' {
            $plan = Get-Plan @(@{ Action = 'Disable'; DN = Get-DN 'svc-erpsync' })
            $plan[0].Warning | Should -Match 'service account'
            (Invoke-Plan $plan)[0].Result | Should -Be 'Done'
            (Get-AccountSummary 'svc-erpsync').Enabled | Should -Be $false
            (Invoke-Plan (Get-Plan @(@{ Action = 'Enable'; DN = Get-DN 'svc-erpsync' })))[0].Result | Should -Be 'Done'
        }
        It 'says so when the person does not have the rights, and changes nothing' {
            $plan = Get-Plan @(@{ Action = 'Remove'; DN = Get-DN 'Walsh, Peter'; GroupDN = Get-DN 'Domain Admins' })
            $plan[0].State | Should -Be 'NoRights'
            { Invoke-Plan $plan } | Should -Throw
            $plan[0].State = 'Ready'
            (Invoke-Plan $plan)[0].Result | Should -Be 'Not changed'
            (Test-GroupAccess 'Domain Admins' 'pwalsh').IsMember | Should -Be $true
        }
        It 'never removes Domain Admins from Administrators' {
            (Get-Plan @(@{ Action = 'Remove'; DN = Get-DN 'Domain Admins'; GroupDN = Get-DN 'Administrators' }))[0].State | Should -Be 'Blocked'
        }
        It 'needs a reason, and stops if the history cannot be written' {
            $plan = Get-Plan @(@{ Action = 'Remove'; DN = Get-DN 'Smith, Jordan'; GroupDN = Get-DN 'AP-Team' })
            { Invoke-Plan $plan ' ' } | Should -Throw
            $old = $script:log
            $script:log = Join-Path $script:out 'x.xlsx'
            { Invoke-Plan $plan } | Should -Throw
            $script:log = $old
            (Test-GroupAccess 'AP-Team' 'jsmith').IsMember | Should -Be $true
        }
        It 'adds someone to a group, warns about admin groups, and never adds the person running it' {
            $item = @{ Action = 'Join'; DN = Get-DN 'Patel, Ravi'; GroupDN = Get-DN 'AP-Team' }
            (Invoke-Plan (Get-Plan @($item)))[0].Result | Should -Be 'Done'
            (Test-GroupAccess 'AP-Team' 'rpatel').IsMember | Should -Be $true
            (Get-Plan @($item))[0].State | Should -Be 'Skip'
            (Get-Plan @(@{ Action = 'Join'; DN = Get-DN 'AP-Team'; GroupDN = Get-DN 'AP-Team' }))[0].State | Should -Be 'Blocked'
            & (Get-Module FyzAudit) { Test-AdminGroup -Context $script:Context -Group (Get-DirectoryGroup -Context $script:Context -Identity 'Domain Admins') } | Should -Be $true
            & (Get-Module FyzAudit) { Test-AdminGroup -Context $script:Context -Group (Get-DirectoryGroup -Context $script:Context -Identity 'AP-Team') } | Should -Be $false
            InModuleScope FyzAudit {
                $person = @($script:Context.Demo.Objects.Values | Where-Object { $_.Name -eq 'Smith, Jordan' })[0]
                $group = @($script:Context.Demo.Objects.Values | Where-Object { $_.Name -eq 'Helpdesk' })[0]
                Mock Get-MySid { $person.Sid }
                @(New-ChangePlan -Context $script:Context -Items @(@{ Action = 'Join'; DN = $person.DN; GroupDN = $group.DN }))[0].State | Should -Be 'Blocked'
                @(New-ChangePlan -Context $script:Context -Items @(@{ Action = 'Set'; DN = $person.DN; Field = 'Title'; Value = 'Boss' }))[0].State | Should -Be 'Blocked'
            }
        }
        It 'changes a detail, records old and new, and can put it back' {
            $item = @{ Action = 'Set'; DN = Get-DN 'Nguyen, Tim'; Field = 'Title'; Value = 'AP Lead' }
            $plan = Get-Plan @($item)
            $plan[0].Old | Should -Be 'AP Specialist'
            (Invoke-Plan $plan)[0].Result | Should -Be 'Done'
            (Get-AuditHistory $script:log).Records[0].Summary | Should -Be 'Changed the job title of Nguyen, Tim from AP Specialist to AP Lead'
            (Get-Plan @($item))[0].State | Should -Be 'Skip'
            # The plan is old by now, so it must not overwrite what is there.
            $plan[0].Value = 'Other'
            (Invoke-Plan $plan)[0].Result | Should -Be 'Not changed'
            $item.Value = 'AP Specialist'
            (Invoke-Plan (Get-Plan @($item)))[0].Result | Should -Be 'Done'
        }
        It 'refuses details it should not change' {
            (Get-Plan @(@{ Action = 'Set'; DN = Get-DN 'Nguyen, Tim'; Field = 'Manager'; Value = Get-DN 'Nguyen, Tim' }))[0].State | Should -Be 'Blocked'
            (Get-Plan @(@{ Action = 'Set'; DN = Get-DN 'AP-Team'; Field = 'Title'; Value = 'x' }))[0].State | Should -Be 'Blocked'
            (Get-Plan @(@{ Action = 'Set'; DN = Get-DN 'Nguyen, Tim'; Field = 'userAccountControl'; Value = '512' }))[0].State | Should -Be 'Blocked'
            (Get-Plan @(@{ Action = 'Set'; DN = Get-DN 'Nguyen, Tim'; Field = 'Title'; Value = ('x' * 5000) }))[0].State | Should -Be 'Blocked'
        }
        It 'notices when the history was edited' {
            (Get-AuditHistory $script:log).Intact | Should -Be $true
            $file = Join-Path $script:log 'history.jsonl'
            [IO.File]::WriteAllText($file, [IO.File]::ReadAllText($file).Replace('Removed Brandt', 'Removed Nobody'))
            (Get-AuditHistory $script:log).Intact | Should -Be $false
        }
        It 'sends AD exactly the change that was approved' {
            InModuleScope FyzAudit {
                $script:sent = New-Object System.Collections.Generic.List[string]
                function Set-ADObject { param($Server, $Identity, $Remove, $Add, $Replace, $Clear, [switch]$Confirm) $null = $Confirm; $script:sent.Add("$Server|$Identity|-$($Remove.member)|+$($Add.member)$(if ($Replace) { '|=' + @($Replace.Keys)[0] + ':' + @($Replace.Values)[0] })$(if ($Clear) { "|clear $Clear" })") }
                function Disable-ADAccount { param($Server, $Identity, [switch]$Confirm) $null = $Confirm; $script:sent.Add("$Server|off|$Identity") }
                $context = @{ Demo = $null; Server = 'dc1' }
                Set-DirectoryChange -Context $context -Plan ([PSCustomObject]@{ Action = 'Remove'; DN = 'CN=u'; GroupDN = 'CN=g' })
                Set-DirectoryChange -Context $context -Plan ([PSCustomObject]@{ Action = 'Disable'; DN = 'CN=u'; GroupDN = '' })
                Set-DirectoryChange -Context $context -Plan ([PSCustomObject]@{ Action = 'Join'; DN = 'CN=u'; GroupDN = 'CN=g' })
                Set-DirectoryChange -Context $context -Plan ([PSCustomObject]@{ Action = 'Set'; DN = 'CN=u'; GroupDN = ''; Field = 'Title'; Value = 'Lead' })
                Set-DirectoryChange -Context $context -Plan ([PSCustomObject]@{ Action = 'Set'; DN = 'CN=g'; GroupDN = ''; Field = 'Owner'; Value = '' })
                $script:sent -join ';' | Should -Be 'dc1|CN=g|-CN=u|+;dc1|off|CN=u;dc1|CN=g|-|+CN=u;dc1|CN=u|-|+|=title:Lead;dc1|CN=g|-|+|clear managedBy'
            }
        }
    }

    Context 'What the code is allowed to do' {
        BeforeAll {
            $script:used = foreach ($file in @(Get-ChildItem (Join-Path $script:root 'src') -Recurse -Filter '*.ps1') + (Get-Item (Join-Path $script:root 'FyzAudit.ps1'))) {
                $ast = [Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$null)
                $ast.FindAll({ param($node) $node -is [Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { [PSCustomObject]@{ File = $file.Name; Command = $_.GetCommandName() } }
            }
        }
        It 'writes to AD only from Changes.ps1, and only in the allowed ways: membership, on or off, and five plain details' {
            $writes = @($script:used | Where-Object { $_.Command -match '^(Set|Add|Remove|New|Disable|Enable|Move|Rename|Clear|Unlock|Reset)-AD[A-Z]' })
            @($writes | ForEach-Object { $_.File } | Sort-Object -Unique) -join ',' | Should -Be 'Changes.ps1'
            @($writes | ForEach-Object { $_.Command } | Sort-Object -Unique) -join ',' | Should -Be 'Disable-ADAccount,Enable-ADAccount,Set-ADObject'
            InModuleScope FyzAudit {
                @($script:ChangeWords.Keys | Sort-Object) -join ',' | Should -Be 'Add,Disable,Enable,Join,Remove,Set'
                @($script:EditFields.Keys | Sort-Object) -join ',' | Should -Be 'Department,Description,Manager,Owner,Title'
            }
        }
        It 'links only to its GitHub page and its maker, and only when someone clicks' {
            $page = [IO.File]::ReadAllText((Join-Path $script:root 'src/report/app.html')) + [IO.File]::ReadAllText((Join-Path $script:root 'src/report/app.js'))
            @([regex]::Matches($page, 'https?://[^"''\s<>)]+') | ForEach-Object { $_.Value } | Where-Object { $_ -notlike 'http://www.w3.org/*' } | Sort-Object -Unique) -join ',' | Should -Be 'https://fyzurrahman.com/,https://github.com/Fyzur/fyzaudit,https://github.com/Fyzur/fyzaudit/issues/new/choose'
        }
        It 'never runs text as code or sends data out' {
            @($script:used | Where-Object { $_.Command -match '^(Invoke-(Expression|WebRequest|RestMethod|Command)|iex|Send-Mail|Start-(Job|Service|BitsTransfer))' }).Count | Should -Be 0
            @($script:used | Where-Object { $_.Command -eq 'Start-Process' } | ForEach-Object { $_.File } | Sort-Object -Unique) -join ',' | Should -Be 'AppServer.ps1'
        }
    }

    Context 'When AD hides account details from this person' {
        BeforeAll {
            $null = Connect-AuditDirectory -Demo
            & (Get-Module FyzAudit) { @($script:Context.Demo.Objects.Values | Where-Object { $_.Account -in 'tnguyen', 'svc-erpsync' }) | ForEach-Object { $_.Control = 0; $_ | Add-Member -NotePropertyName Hidden -NotePropertyValue $true -Force } }
        }
        AfterAll { $null = Connect-AuditDirectory -Demo }
        It 'reads a missing account status as hidden, not as fine' {
            InModuleScope FyzAudit {
                (ConvertTo-AuditAccount ([PSCustomObject]@{ ObjectClass = 'user'; Name = 'a' })).Hidden | Should -Be $true
                (ConvertTo-AuditAccount ([PSCustomObject]@{ ObjectClass = 'user'; Name = 'a'; userAccountControl = 512 })).Hidden | Should -Be $false
                (ConvertTo-AuditAccount ([PSCustomObject]@{ ObjectClass = 'group'; Name = 'g' })).Hidden | Should -Be $false
            }
        }
        It 'says Unknown, never Enabled' {
            $row = @(Get-GroupAccess 'AP-Team' | Where-Object { $_.Account -eq 'tnguyen' })[0]
            $row.Status | Should -Be 'Unknown'
            $audit = New-AuditPackage -Group 'AP-Team' -OutputPath (Join-Path $script:out 'hiddengroup')
            $audit.Result | Should -Be 'Incomplete'
            @(Import-Csv (Join-Path $audit.Folder 'results.csv') | Where-Object { $_.Account -eq 'tnguyen' })[0].Level | Should -Be 'High'
        }
        It 'makes the audit incomplete, even when it looks for one thing' {
            foreach ($find in @(), @('OldPassword')) {
                $audit = New-AuditPackage -Type Service -Finding $find -OutputPath (Join-Path $script:out 'hidden')
                $audit.Result | Should -Be 'Incomplete'
            }
        }
        It 'will not turn an account on or off without knowing how it is now' {
            $plan = & (Get-Module FyzAudit) { $dn = @($script:Context.Demo.Objects.Values | Where-Object { $_.Account -eq 'tnguyen' })[0].DN; @(New-ChangePlan -Context $script:Context -Items @(@{ Action = 'Disable'; DN = $dn }))[0] }
            $plan.State | Should -Be 'NoRights'
        }
    }

    Context 'Finding people and choosing checks' {
        It 'finds a person by email and by employee ID' {
            InModuleScope FyzAudit {
                $person = @($script:Context.Demo.Objects.Values | Where-Object { $_.Account -eq 'tnguyen' })[0]
                @(Find-DirectoryUser -Context $script:Context -Text 'tnguyen@corp' | ForEach-Object { $_.DN }) -contains $person.DN | Should -Be $true
                @(Get-DirectoryAccount -Context $script:Context -Identity $person.EmployeeID)[0].DN | Should -Be $person.DN
            }
        }
        It 'lists only what was asked for, and says so' {
            $audit = New-AuditPackage -Type GroupHealth -Finding 'NoGroupOwner' -OutputPath (Join-Path $script:out 'only')
            $rows = @(Import-Csv (Join-Path $audit.Folder 'results.csv'))
            $rows.Count | Should -BeGreaterThan 0
            [IO.File]::ReadAllText((Join-Path $audit.Folder 'report.html')) | Should -Match 'set up to show only: No owner recorded'
        }
        It 'does not count a narrowed audit as compliance evidence' {
            InModuleScope FyzAudit {
                $audit = @{ type = 'Service'; domain = 'corp.example'; demo = $false; started = (Format-AuditDate ([DateTime]::UtcNow)); result = 'Complete'; findings = @{}; only = @('OldEncryption'); base = '' }
                $state = { @((Get-ComplianceStatus -Library @{ checklists = @(); audits = @() } -Audits @($audit) -Domain 'corp.example' -Demo $false) | ForEach-Object { $_.controls } | Where-Object { $_.state -ne 'Never' }).Count }
                & $state | Should -Be 0
                $audit.only = @(); $audit.base = 'OU=Part,DC=corp,DC=example'
                & $state | Should -Be 0
                $audit.base = ''
                & $state | Should -BeGreaterThan 0
            }
        }
        It 'reads names from the right column of a list' {
            InModuleScope FyzAudit {
                (ConvertTo-NameList -Kind group -Rows @(@('Name', 'Group'), @('x', 'AP-Team'), @('y', '# note'), @('z', 'AP-Team'), @('z', 'Helpdesk'))).Names -join ',' | Should -Be 'AP-Team,Helpdesk'
                (ConvertTo-NameList -Kind user -Rows @(@('Full name', 'Email'), @('Tim', 'tnguyen@corp.example'))).Names -join ',' | Should -Be 'tnguyen@corp.example'
                (ConvertTo-NameList -Kind user -Rows @(, @('tnguyen'))).Names -join ',' | Should -Be 'tnguyen'
                { ConvertTo-NameList -Kind user -Rows @() } | Should -Throw
            }
        }
    }

    Context 'Several domains' {
        BeforeAll { $script:both = Connect-AuditDirectory -Demo -Server 'corp.example', 'emea.corp.example' }
        AfterAll { $null = Connect-AuditDirectory -Demo }
        It 'follows a nested group into another domain' {
            $row = @(Get-GroupAccess 'Global-Reports' | Where-Object { $_.Name -eq 'Rossi, Sofia' })[0]
            $row.Paths | Should -Be 'Global-Reports > EMEA-Finance (emea.corp.example)'
        }
        It 'audits every connected domain in one go' {
            $found = New-AuditPackage -Type Service -OutputPath $script:out
            $domains = @(Import-Csv (Join-Path $found.Folder 'results.csv') | ForEach-Object { $_.Domain } | Sort-Object -Unique)
            $domains -join ',' | Should -Be 'corp.example,emea.corp.example'
        }
        It 'never hides a domain that could not be reached' {
            $result = Connect-AuditDirectory -Demo -Server 'corp.example', 'legacy.example'
            @($result.Domains | Where-Object { -not $_.Ok }).Count | Should -Be 1
            (New-AuditPackage -Type Inactive -OutputPath $script:out).Result | Should -Be 'Incomplete'
        }
        It 'finds the domains around this one' { @(Find-AuditDomain).Count | Should -Be 3 }
        It 'removes a member through the domain that owns the group' {
            InModuleScope FyzAudit {
                $null = Connect-AuditDirectory -Demo -Server 'corp.example', 'emea.corp.example'
                $context = Get-AuditContext
                $group = Get-DirectoryGroup -Context $context -Identity 'CN=EMEA-Finance,OU=Groups,DC=emea,DC=corp,DC=example'
                $plan = @{ Action = 'Remove'; Name = 'Dubois, Marc'; DN = 'CN=Dubois\, Marc,OU=Staff,DC=emea,DC=corp,DC=example'; Group = 'EMEA-Finance'; GroupDN = $group.DN }
                Set-DirectoryChange -Context $context -Plan ([PSCustomObject]$plan)
                Test-DirectMember -Context $context -GroupDN $group.DN -MemberDN $plan.DN | Should -Be $false
            }
        }
    }

    Context 'Leavers, least privilege and domain settings' {
        BeforeAll {
            $null = Connect-AuditDirectory -Demo
            $now = [DateTime]::UtcNow
            $leavers = @([PSCustomObject]@{ Id = 'jsmith'; Left = $now.AddDays(-60) }, [PSCustomObject]@{ Id = 'lbrandt'; Left = $now.AddDays(-200) }, [PSCustomObject]@{ Id = 'tnguyen'; Left = $now.AddDays(9) }, [PSCustomObject]@{ Id = '99999'; Name = 'Old, Timer'; Left = $now })
            $script:left = @(Import-Csv (Join-Path (New-AuditPackage -Type Leaver -Leaver $leavers -OutputPath $script:out).Folder 'results.csv'))
            $script:rights = @(Import-Csv (Join-Path (New-AuditPackage -Type Privilege -Pair 'ERP-Payments-Approve + Vendor-Create' -Framework ISO27001 -OutputPath $script:out).Folder 'results.csv'))
            $script:setup = @(Import-Csv (Join-Path (New-AuditPackage -Type Domain -OutputPath $script:out).Folder 'results.csv'))
        }
        It 'catches a leaver who can still sign in, and did' {
            $codes = @($script:left | Where-Object { $_.Account -eq 'jsmith' })[0].FlagCodes
            $codes | Should -Match 'LeaverActive'
            $codes | Should -Match 'LeaverSignedIn'
        }
        It 'catches an account that was disabled late' { @($script:left | Where-Object { $_.Account -eq 'lbrandt' })[0].FlagCodes | Should -Match 'LeaverLate' }
        It 'leaves someone alone who has not left yet' { @($script:left | Where-Object { $_.Account -eq 'tnguyen' })[0].Level | Should -Be 'OK' }
        It 'lists people who have no account' { @($script:left | Where-Object { $_.Name -eq 'Old, Timer' })[0].Status | Should -Be 'No account' }
        It 'finds rights given out outside the admin groups' { @($script:rights | Where-Object { $_.Account -eq 'rpatel' })[0].Reasons | Should -Match 'Through Helpdesk, can reset passwords' }
        It 'finds people in two groups that should not mix, and names the control' {
            $row = @($script:rights | Where-Object { $_.Account -eq 'dcole' })[0]
            $row.FlagCodes | Should -Match 'ToxicPair'
            $row.Controls | Should -Match 'A\.5\.3'
        }
        It 'flags weak password rules' { @($script:setup | Where-Object { $_.Name -eq 'Lockout after wrong passwords' })[0].Level | Should -Be 'High' }
        It 'names only rights that let someone take over accounts' {
            InModuleScope FyzAudit {
                $all = '00000000-0000-0000-0000-000000000000'
                ConvertTo-RightName -Mask 0xF01FF -ObjectType $all | Should -Be 'FullControl'
                ConvertTo-RightName -Mask 0x100 -ObjectType '00299570-246d-11d0-a768-00aa006e0529' | Should -Be 'ResetPassword'
                ConvertTo-RightName -Mask 0x100 -ObjectType '1131f6ad-9c07-11d1-f79f-00c04fc2dcd2' -AtRoot $true | Should -Be 'Replicate'
                ConvertTo-RightName -Mask 0x20 -ObjectType 'bf9679c0-0de6-11d0-a285-00aa003049e2' | Should -Be 'EditMembers'
                ConvertTo-RightName -Mask 0x20094 -ObjectType $all | Should -BeNullOrEmpty
                ConvertTo-RightName -Mask 0x20 -ObjectType '77b5b886-944a-11d1-aebd-0000f80367c1' | Should -BeNullOrEmpty
            }
        }
        It 'reads the day an account was disabled from AD metadata' {
            InModuleScope FyzAudit {
                $xml = '<DS_REPL_ATTR_META_DATA><pszAttributeName>userAccountControl</pszAttributeName><dwVersion>4</dwVersion><ftimeLastOriginatingChange>2026-03-04T10:00:00Z</ftimeLastOriginatingChange></DS_REPL_ATTR_META_DATA>'
                Format-AuditDate (Get-ControlChangeDate @($xml)) | Should -Be '2026-03-04'
            }
        }
        It 'knows every finding it can report' {
            InModuleScope FyzAudit {
                foreach ($code in $script:FlagAdvice.Keys) { $script:FlagNames.Contains($code) | Should -Be $true -Because $code }
                foreach ($frame in $script:Frameworks.Values) { foreach ($control in $frame.Controls) { foreach ($code in $control.Codes -split ' ') { $script:FlagNames.Contains($code) | Should -Be $true -Because $code } } }
            }
        }
    }

    Context 'Lists from HR' {
        It 'reads <Name>' -TestCases @(
            @{ Name = 'month first'; Text = "Employee ID,Name,Termination date`n41,`"Lee, Ann`",03/25/2026"; Expect = '2026-03-25' }
            @{ Name = 'day first'; Text = "Account;Leaving date`nalee;25/03/2026"; Expect = '2026-03-25' }
            @{ Name = 'a bare list'; Text = "alee,2026-03-25`nbkim,2026-03-26"; Expect = '2026-03-25' }
            @{ Name = 'written months'; Text = "Email,End date`na@x.example,25 Mar 2026"; Expect = '2026-03-25' }
        ) {
            param($Text, $Expect)
            $wanted = $Expect; $words = $Text
            $got = & (Get-Module FyzAudit) { param($t) $l = ConvertTo-LeaverList -Rows @(Read-ListRow -Bytes $script:Utf8.GetBytes($t) -Name 'x.csv'); "$(Format-AuditDate $l.People[0].Left)|$($l.Unsure)" } $words
            $got | Should -Be "$wanted|False"
        }
        It 'does not guess when a date could be read two ways' {
            $file = Join-Path $script:out 'dates.csv'
            Set-Content -LiteralPath $file -Value "Employee ID,Left`n1,03/04/2026"
            { Import-LeaverList -Path $file } | Should -Throw
            (Import-LeaverList -Path $file -DateOrder Day).Left.Month | Should -Be 4
        }
        It 'refuses a workbook that is not one' { InModuleScope FyzAudit { { Read-WorkbookRow -Bytes ([byte[]](1, 2, 3)) } | Should -Throw } }
    }

    Context 'Saved audits and checklists' {
        It 'saves an audit, runs it again and shows what changed' {
            $answer = & (Get-Module FyzAudit) {
                param($Folder)
                $null = Connect-AuditDirectory -Demo
                $session = New-AppSession -Demo $true -OutputPath $Folder
                $ask = { param($Action, $Body) Invoke-AppAction -Session $session -Action $Action -Body (ConvertTo-Json $Body -Depth 6 | ConvertFrom-Json) }
                $null = & $ask 'connect' @{ demo = $true }
                $options = @{ type = 'Service'; staleDays = 90; passwordDays = 365; prefixes = @('svc'); properties = @('Manager') }
                $id = (& $ask 'saveaudit' @{ outputPath = $Folder; audit = @{ name = 'Monthly'; every = 31; options = $options } }).id
                $null = & $ask 'savechecklist' @{ outputPath = $Folder; checklist = @{ name = 'Client'; controls = @(@{ ref = 'AC-1'; text = 'Checked monthly'; audit = $id; every = 31 }) } }
                $before = @((& $ask 'library' @{ outputPath = $Folder }).lists | Where-Object { $_.own })[0].controls[0].state
                $audit = Get-SavedAudit -Name 'Monthly' -Path $Folder
                $null = New-AuditPackage @audit -OutputPath $Folder
                $service = @((Get-AuditContext).Demo.Objects.Values | Where-Object { $_.Name -eq 'svc-oldcrm' })[0]
                (Get-AuditContext).Demo.Objects.Remove($service.DN)
                $second = New-AuditPackage @audit -OutputPath $Folder
                $after = @((& $ask 'library' @{ outputPath = $Folder }).lists | Where-Object { $_.own })[0].controls[0]
                $blocked = ''
                try { $null = & $ask 'deleteitem' @{ outputPath = $Folder; kind = 'audits'; id = $id } } catch { $blocked = $_.Exception.Message }
                @{ before = $before; after = $after.state; changes = $second.Changes; blocked = $blocked; raw = [IO.File]::ReadAllText((Join-Path $Folder 'library.json')) }
            } (Join-Path $script:out 'saved')
            $answer.before | Should -Be 'Never'
            $answer.after | Should -Be 'Findings'
            $answer.changes | Should -Be 1
            $answer.blocked | Should -Match 'Client'
            $answer.raw | Should -Not -Match '"Count":'
        }
        It 'calls old evidence out of date' {
            InModuleScope FyzAudit {
                Get-RunState -Audit @{ started = '2020-01-01 00:00:00 UTC'; result = 'Complete' } -Every 90 -Open 0 | Should -Be 'Due'
                Get-RunState -Audit @{ started = (Format-AuditDate ([DateTime]::UtcNow)); result = 'Complete' } -Every 90 -Open 0 | Should -Be 'Good'
            }
        }
        It 'does not pass a conflict of duties check when no conflicts were named' {
            InModuleScope FyzAudit {
                $audit = @{ type = 'Privilege'; domain = 'corp.example'; demo = $false; started = (Format-AuditDate ([DateTime]::UtcNow)); result = 'Complete'; findings = @{}; pairs = 0 }
                $state = { @((Get-ComplianceStatus -Library @{ checklists = @(); audits = @() } -Audits @($audit) -Domain 'corp.example' -Demo $false)[0].controls | Where-Object { $_.ref -eq 'A.5.3' })[0].state }
                & $state | Should -Be 'Never'
                $audit.pairs = 1
                & $state | Should -Be 'Good'
            }
        }
        It 'never counts demo results as evidence for a real domain' {
            InModuleScope FyzAudit {
                $audit = @{ type = 'Service'; domain = 'corp.example'; demo = $true; started = (Format-AuditDate ([DateTime]::UtcNow)); result = 'Complete'; findings = @{} }
                $lists = @(Get-ComplianceStatus -Library @{ checklists = @(); audits = @() } -Audits @($audit) -Domain 'corp.example' -Demo $false)
                @($lists | ForEach-Object { $_.controls } | Where-Object { $_.state -ne 'Never' }).Count | Should -Be 0
            }
        }
    }

    Context 'Access reviews' {
        It 'goes from sending to sign-off, with proof' {
            $answer = & (Get-Module FyzAudit) {
                param($Folder)
                $null = Connect-AuditDirectory -Demo
                $context = Get-AuditContext
                $audit = New-AuditPackage -Group 'ERP-Payments-Approve' -OutputPath $Folder
                $due = Format-AuditDate ([DateTime]::UtcNow.AddDays(9))
                $review = New-AccessCampaign -Context $context -AuditFolder $audit.Folder -OutputPath $Folder -By Manager -Fallback 'IT Security' -Due $due
                $state = Read-JsonFile (Join-Path $review 'review.json')
                $own = @($state.Items | Where-Object { $_.Reviewer -eq $_.Name }).Count
                $unread = @($state.Items | Where-Object { $_.Kind -eq 'Unreadable' }).Count
                $file = @(Get-ChildItem -LiteralPath (Join-Path $review 'Send') | Where-Object { $_.Name -like 'Cole*' })[0].FullName
                $rows = @(Read-WorkbookRow -Bytes ([IO.File]::ReadAllBytes($file)))
                for ($i = 1; $i -lt $rows.Count; $i++) { $rows[$i][0] = 'Keep' }
                $rows[1][0] = 'remove'
                $csv = @($rows | ForEach-Object { @($_ | ForEach-Object { '"' + ([string]$_).Replace('"', '""') + '"' }) -join ',' }) -join "`n"
                $said = Import-CampaignAnswer -Folder $review -Bytes $script:Utf8.GetBytes($csv) -Name 'cole.csv'
                $refused = 0
                try { $null = Import-CampaignAnswer -Folder $review -Bytes $script:Utf8.GetBytes($csv.Replace($state.Code, 'aaaaaaaaaaaa')) -Name 'other.csv' } catch { $refused++ }
                try { Complete-AccessCampaign -Context $context -Folder $review -Note '' } catch { $refused++ }
                $open = @((Read-JsonFile (Join-Path $review 'review.json')).Items | Where-Object { -not $_.Decision } | ForEach-Object { $_.Id })
                Set-CampaignDecision -Folder $review -Id $open -Decision 'Keep' -Comment ''
                $out = @((Read-JsonFile (Join-Path $review 'review.json')).Items | Where-Object { $_.Decision -eq 'Remove' })
                $plan = @(New-ChangePlan -Context $context -Items @($out | ForEach-Object { @{ Action = 'Remove'; Name = $_.Name; DN = $_.DN; Group = $_.Group; GroupDN = $_.GroupDN } }))
                $null = @(Invoke-ChangePlan -Context $context -Plans $plan -Reason 'Review' -HistoryFolder $Folder)
                Complete-AccessCampaign -Context $context -Folder $review -Note ''
                try { Set-CampaignDecision -Folder $review -Id $open -Decision 'Remove' -Comment '' } catch { $refused++ }
                $end = Get-CampaignSummary $review
                @{ own = $own; unread = $unread; said = $said; refused = $refused; out = $out.Count; state = $end.state; removed = $end.removed; evidence = Test-Path -LiteralPath (Join-Path $review 'evidence.xlsx'); intact = (Get-AuditHistory $Folder).Intact; raw = [IO.File]::ReadAllText((Join-Path $review 'review.json')) }
            } (Join-Path $script:out 'review')
            $answer.own | Should -Be 0
            $answer.unread | Should -Be 1
            $answer.said | Should -Match '^4 answers taken in from Cole, Dana'
            $answer.refused | Should -Be 3
            $answer.out | Should -Be 1
            $answer.removed | Should -Be 1
            $answer.state | Should -Be 'Signed off'
            $answer.evidence | Should -Be $true
            $answer.intact | Should -Be $true
            $answer.raw | Should -Not -Match '"Count":'
        }
        It 'gives more time and hands items over, but never to the person being reviewed' {
            $answer = & (Get-Module FyzAudit) {
                param($Folder)
                $null = Connect-AuditDirectory -Demo
                $context = Get-AuditContext
                $audit = New-AuditPackage -Group 'AP-Team' -OutputPath $Folder
                $review = New-AccessCampaign -Context $context -AuditFolder $audit.Folder -OutputPath $Folder -By Manager -Fallback 'IT Security' -Due (Format-AuditDate ([DateTime]::UtcNow.AddDays(9)))
                $new = Format-AuditDate ([DateTime]::UtcNow.AddDays(30))
                Set-CampaignDue -Folder $review -Due $new
                $refused = 0
                try { Set-CampaignDue -Folder $review -Due '2020-01-01' } catch { $refused++ }
                $items = @((Read-JsonFile (Join-Path $review 'review.json')).Items)
                $tim = @($items | Where-Object { $_.Name -like 'Nguyen*' })[0]
                $other = @($items | Where-Object { $_.DN -ne $tim.DN -and $_.DN -like '*Brandt*' })[0]
                try { $null = Set-CampaignReviewer -Context $context -Folder $review -Id @($tim.Id) -ReviewerDN $tim.DN } catch { $refused++ }
                $said = Set-CampaignReviewer -Context $context -Folder $review -Id @($tim.Id, $other.Id) -ReviewerDN $tim.DN
                $state = Read-JsonFile (Join-Path $review 'review.json')
                @{ refused = $refused; due = ($state.Due -eq $new); said = $said; who = @($state.Items | Where-Object { $_.Id -eq $other.Id })[0].Reviewer; file = @(Get-ChildItem -LiteralPath (Join-Path $review 'Send') | Where-Object { $_.Name -like 'Nguyen*' }).Count }
            } (Join-Path $script:out 'handover')
            $answer.refused | Should -Be 2
            $answer.due | Should -Be $true
            $answer.said | Should -Match '^1 item handed to Nguyen, Tim.*1 left out'
            $answer.who | Should -Be 'Nguyen, Tim'
            $answer.file | Should -Be 1
        }
    }
}
