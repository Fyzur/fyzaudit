$script:AuditTypes = [ordered]@{
    Group       = 'Group audit'
    User        = 'User audit'
    Service     = 'Service account audit'
    Admin       = 'Admin rights audit'
    Inactive    = 'Inactive account audit'
    Disabled    = 'Disabled account audit'
    GroupHealth = 'Group health audit'
    Leaver      = 'Leaver audit'
    Privilege   = 'Least privilege audit'
    Domain      = 'Domain settings audit'
}

function New-AuditPackage {
    <#
    .SYNOPSIS
        Runs an audit and saves a report, an Excel workbook, CSV files and evidence of how it was made.
    .DESCRIPTION
        Reads Active Directory as the person running it. It never changes anything in AD.
    .PARAMETER Type
        Group: who can get in through a group. User: every group an account is in.
        Service: service accounts and their risks. Admin: who has admin rights.
        Inactive: accounts nobody uses. Disabled: disabled accounts that still have groups.
        GroupHealth: groups that are empty or have no owner. Leaver: people HR says have left.
        Privilege: rights beyond what people need. Domain: password rules and other domain settings.
    .PARAMETER Group
        The groups for a Group audit, by name, DN or SID.
    .PARAMETER User
        The accounts for a User audit, by account name, DN or UPN.
    .PARAMETER OutputPath
        Where to create the package folder. The current folder by default.
    .PARAMETER StaleDays
        Days without a sign-in before an account counts as stale. 90 by default.
    .PARAMETER PasswordDays
        Days before the password of a service or admin account counts as old. 365 by default.
    .PARAMETER ServicePrefix
        How your service account names begin.
    .PARAMETER IncludeNeverExpires
        In a Service audit, also list accounts whose password never expires. Finds service accounts with ordinary names.
    .PARAMETER Include
        In an Inactive audit: Users, Computers or Both.
    .PARAMETER SearchBase
        Look only in this OU, given as a DN. For Service, Inactive, Disabled and GroupHealth.
    .PARAMETER Leaver
        For a Leaver audit: objects with Id, Left (a date) and an optional Name. See Import-LeaverList.
    .PARAMETER GraceDays
        Days HR and IT have to disable a leaver before it counts as late. 1 by default.
    .PARAMETER Pair
        For a Privilege audit: groups one person should not hold together, written as 'First group + Second group'.
    .PARAMETER SkipCompare
        For a Privilege audit: do not compare people with their teammates. Faster in large domains.
    .PARAMETER Finding
        Show only these findings, by code, such as NoGroupOwner or OldPassword. The report says so.
    .PARAMETER Framework
        Label findings with the controls of ISO27001, PCIDSS, SOX or CIS.
    .PARAMETER SavedId
        The saved audit this run belongs to. Set by the tool.
    .PARAMETER Property
        Which account details to include. All of them by default. Leave out what your reviewers do not need.
    .PARAMETER ExtraProperty
        More AD attributes to include, by their LDAP name, such as company or extensionAttribute1.
    .PARAMETER Title
        A name for the audit, shown at the top of the report.
    .EXAMPLE
        New-AuditPackage -Group 'Finance-Share-RW', 'ERP-Admins' -OutputPath C:\Audits
    .EXAMPLE
        New-AuditPackage -Type Service -PasswordDays 180
    #>
    [CmdletBinding()]
    param(
        [ValidateSet('Group', 'User', 'Service', 'Admin', 'Inactive', 'Disabled', 'GroupHealth', 'Leaver', 'Privilege', 'Domain')][string]$Type = 'Group',
        [string[]]$Group = @(), [string[]]$User = @(),
        [string]$OutputPath = '.',
        [ValidateRange(15, 3650)][int]$StaleDays = 90,
        [ValidateRange(15, 3650)][int]$PasswordDays = 365,
        [AllowEmptyCollection()][string[]]$ServicePrefix = $script:DefaultServicePrefix,
        [switch]$IncludeNeverExpires,
        [ValidateSet('Users', 'Computers', 'Both')][string]$Include = 'Users',
        [string]$SearchBase = '',
        [object[]]$Leaver = @(), [ValidateRange(0, 365)][int]$GraceDays = 1,
        [AllowEmptyCollection()][string[]]$Finding = @(),
        [string[]]$Pair = @(), [switch]$SkipCompare, [ValidateRange(2, 200)][int]$OutlierGap = 3,
        [ValidateSet('', 'ISO27001', 'PCIDSS', 'SOX', 'CIS')][string]$Framework = '',
        [AllowEmptyCollection()][ValidateSet('EmployeeID', 'Title', 'Department', 'Manager', 'Email', 'LastLogon', 'PasswordSet', 'Created')]
        [string[]]$Property = @('EmployeeID', 'Title', 'Department', 'Manager', 'Email', 'LastLogon', 'PasswordSet', 'Created'),
        [string[]]$ExtraProperty = @(),
        [string]$Title = '', [string]$SavedId = ''
    )

    $context = Get-AuditContext
    $context.Cache.Clear()
    $context.Parents.Clear()
    $context.Queries.Clear()
    $started = [DateTime]::UtcNow
    $clean = { param($List) @($List | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ } | Select-Object -Unique) }
    $Finding = @($Finding | Where-Object { $_ } | Select-Object -Unique)
    foreach ($code in $Finding) { if (-not $script:FlagNames.Contains($code)) { throw "There is no finding called '$code'." } }
    $names = @()
    if ($Type -eq 'Group') { $names = & $clean $Group; if (-not @($names).Count) { throw 'No group names were given.' } }
    if ($Type -eq 'User') { $names = & $clean $User; if (-not @($names).Count) { throw 'No user names were given.' } }
    $places = @(Get-SelectedContext $context)
    $SearchBase = $SearchBase.Trim()
    if ($Type -notin 'Service', 'Inactive', 'Disabled', 'GroupHealth', 'Privilege') { $SearchBase = '' }
    if ($SearchBase) {
        # An OU belongs to one domain, so look only there.
        $places = @($places | Where-Object { $_.Domain -eq (Get-DnsFromDN $SearchBase) })
        if ($SearchBase -notmatch '^(OU|CN|DC)=.+' -or -not $places.Count) { throw "The OU must be a full path in a connected domain, such as OU=Service Accounts,$($context.SearchBase)." }
    }
    $leavers = @()
    if ($Type -eq 'Leaver') {
        $leavers = @($Leaver | Where-Object { $_ -and ([string]$_.Id).Trim() } | ForEach-Object { [PSCustomObject]@{ Id = ([string]$_.Id).Trim(); Name = [string]$_.Name; Left = $_.Left } })
        if (-not $leavers.Count) { throw 'The leaver list is empty.' }
    }
    if ($Type -in 'Group', 'User') {
        # A plain name is looked for in every connected domain.
        $names = @(foreach ($item in $names) {
                if ((Get-DnsFromDN $item) -or $places.Count -eq 1 -or $Type -eq 'User') { $item; continue }
                $hits = @(foreach ($place in $places) { try { (Get-DirectoryGroup -Context $place -Identity $item).DN } catch { $null = $_ } })
                if ($hits.Count) { $hits } else { $item }
            })
    }

    $labels = [ordered]@{
        Group = 'Access to'; Name = 'Name'; Account = 'Account'; EmployeeID = 'Employee ID'; Kind = 'Type'; Status = 'Status'; Access = 'Access'; AccessPath = 'Access path'
        Level = 'Level'; Reasons = 'Why it is flagged'; NextSteps = 'Suggested next step'; Services = 'Runs'; AdminThrough = 'Admin through'; GroupCount = 'Groups'; Title = 'Title'; Department = 'Department'
        Manager = 'Manager or owner'; Email = 'Email'; LeftOn = 'Left on'; DisabledOn = 'Disabled on'; LastLogon = 'Last sign-in'; PasswordSet = 'Password set'; Created = 'Created'; Description = 'Description'; Controls = 'Controls'; FlagCodes = 'Flag codes'; Domain = 'Domain'; DN = 'AD location'
    }
    $allProperties = @($script:ReviewProperties | ForEach-Object { $_.Id })
    $dropped = @($allProperties | Where-Object { $Property -notcontains $_ })
    $extras = & $clean $ExtraProperty
    foreach ($item in $extras) { if ($labels.Contains($item)) { throw "'$item' is already included. Choose it from the standard details." } }
    Assert-ExtraProperty -Context $context -Name $extras
    Set-ContextExtra $context @($extras)

    $setting = @{ StaleDays = $StaleDays; PasswordDays = $PasswordDays; Now = $started; ServicePattern = ConvertTo-ServicePattern $ServicePrefix; OutlierGap = $OutlierGap }
    $hiddenIn = [ordered]@{}
    if ($Type -in 'Service', 'Inactive', 'Disabled', 'Privilege', 'Leaver') { foreach ($place in $places) { $hiddenIn[$place.Domain] = Get-HiddenAccountCount -Context $place -SearchBase $SearchBase } }
    $setting.Hidden = ($hiddenIn.Values | Measure-Object -Sum).Sum
    $privileged = [PSCustomObject]@{ Map = @{}; Accounts = @{}; Groups = @{}; Warnings = @() }
    if ($Type -notin 'GroupHealth', 'Domain') {
        $warnings = @()
        foreach ($place in $places) {
            Write-Progress -Activity 'Audit' -Status "Reading admin groups in $($place.Domain)"
            $part = Get-PrivilegedMap -Context $place -DomainSid $place.DomainSid
            foreach ($key in $part.Map.Keys) { if ($privileged.Map.ContainsKey($key)) { foreach ($item in $part.Map[$key]) { $privileged.Map[$key].Add($item) } } else { $privileged.Map[$key] = $part.Map[$key] } }
            foreach ($key in $part.Accounts.Keys) { $privileged.Accounts[$key] = $part.Accounts[$key] }
            foreach ($key in $part.Groups.Keys) { $privileged.Groups[$key] = $true }
            $warnings += @($part.Warnings)
        }
        $privileged.Warnings = $warnings
    }
    $parts = @(switch ($Type) {
            'Group' { Get-GroupCollection -Context $context -Setting $setting -Name $names -Privileged $privileged }
            'User' { Get-UserCollection -Context $context -Setting $setting -Name $names -Privileged $privileged }
            'Leaver' { Get-LeaverCollection -Context $context -Setting $setting -Leavers $leavers -GraceDays $GraceDays -Privileged $privileged }
            default {
                foreach ($place in $places) {
                    switch ($Type) {
                        'Admin' {
                            $targets = @(Get-PrivilegedTarget -DomainSid $place.DomainSid)
                            Get-GroupCollection -Context $place -Setting $setting -Name @($targets | ForEach-Object { $_.Sid }) -Privileged $privileged -SkipFlag 'Privileged' -Optional @($targets | Where-Object { $_.Optional } | ForEach-Object { $_.Sid })
                        }
                        'GroupHealth' { Get-GroupHealthCollection -Context $place -SearchBase $SearchBase }
                        'Privilege' { Get-PrivilegeCollection -Context $place -Setting $setting -Privileged $privileged -Pair @($Pair | Where-Object { $_ -and $_.Trim() }) -Compare (-not $SkipCompare) -SearchBase $SearchBase }
                        'Domain' { Get-DomainCollection -Context $place }
                        default { Get-AccountCollection -Context $place -Setting $setting -Type $Type -SearchBase $SearchBase -ServicePrefix $ServicePrefix -NeverExpires ([bool]$IncludeNeverExpires) -Include $Include -Privileged $privileged }
                    }
                }
            }
        })
    $result = $parts[0]
    foreach ($part in @($parts | Select-Object -Skip 1)) { foreach ($key in @($result.Keys)) { foreach ($item in $part[$key]) { $result[$key].Add($item) } } }
    # A domain that was asked for and could not be reached makes the audit incomplete. It is never left out quietly.
    foreach ($name in @($context.Missing)) { if (-not $SearchBase) { $result.Checks.Add((New-CheckRecord -Name "Domain $name" -Result 'Failed' -Detail 'This domain could not be reached, so its accounts are missing here.')) } }
    # The same goes for accounts whose details are hidden: a search passes them by without a word.
    if ($Type -in 'Group', 'User', 'Admin') { $hiddenIn['these results'] = @($result.Rows | Where-Object { @($_.Flags | Where-Object { $_.Code -eq 'DetailsHidden' }).Count } | ForEach-Object { $_.DN } | Select-Object -Unique).Count }
    foreach ($name in $hiddenIn.Keys) {
        if (-not $hiddenIn[$name]) { continue }
        $check = New-CheckRecord -Name "Account details in $name" -Result 'Incomplete' -Detail "AD hides the status and password settings of $($hiddenIn[$name]) accounts from $(Get-RunIdentity), so they could not be checked. $(Get-HiddenAdvice)"
        $check.NotReadable = $hiddenIn[$name]
        $result.Checks.Add($check)
        $result.Warnings.Add($check.Detail)
    }
    if ($Finding.Count) {
        foreach ($row in $result.Rows) { $row.Flags = @($row.Flags | Where-Object { $Finding -contains $_.Code }); $row.Level = Get-HighestLevel $row.Flags }
        $kept = @($result.Rows | Where-Object { $_.Flags.Count })
        $result.Rows.Clear()
        $stay = @{}
        foreach ($row in $kept) { $result.Rows.Add($row); $stay[$row.DN] = $true }
        $members = @($result.Members | Where-Object { $stay.ContainsKey($_.DN) })
        $result.Members.Clear()
        foreach ($member in $members) { $result.Members.Add($member) }
        $result.Warnings.Add("This audit was set up to show only: $(@($Finding | ForEach-Object { $script:FlagNames[$_] }) -join '; '). Other problems are not listed here.")
    }
    Add-FlagControl -Rows $result.Rows -Framework $Framework
    if ($Type -notin 'Group', 'Admin', 'User') {
        $sorted = @($result.Rows | Sort-Object @{ e = { @('High', 'Review', 'Info', 'OK').IndexOf($_.Level) } }, Name)
        $result.Rows.Clear()
        foreach ($row in $sorted) { $result.Rows.Add($row) }
    }
    foreach ($text in $privileged.Warnings) { $result.Warnings.Add($text) }
    foreach ($row in $result.Rows) { foreach ($item in $dropped) { $row.$item = '' } }
    $changes = $null
    Write-Progress -Activity 'Audit' -Completed

    $finished = [DateTime]::UtcNow
    $resultText = 'Incomplete'
    if (@($result.Checks | Where-Object { $_.Result -ne 'Match' }).Count -eq 0 -and $privileged.Warnings.Count -eq 0) { $resultText = 'Complete' }
    $titleText = $Title.Trim()
    if (-not $titleText) { $titleText = $script:AuditTypes[$Type] }
    $run = [ordered]@{
        Title = $titleText; Type = $Type; TypeName = $script:AuditTypes[$Type]; Product = $script:ToolName; Tool = "$script:ToolName $script:ToolVersion"
        Demo = [bool]$context.Demo; Result = $resultText; RunBy = Get-RunIdentity; Computer = [Environment]::MachineName; PowerShell = [string]$PSVersionTable.PSVersion
        Started = Format-AuditDate $started -Time; Finished = Format-AuditDate $finished -Time; Domain = @($places | ForEach-Object { $_.Domain }) -join ', '; DomainController = @($places | ForEach-Object { $_.Server }) -join ', '; HighestUsn = @($places | ForEach-Object { $_.Usn }) -join ', '
        Framework = $Framework; FrameworkName = $(if ($Framework) { $script:Frameworks[$Framework].Name } else { '' }); GraceDays = $GraceDays; SavedId = $SavedId; Pairs = @($Pair | Where-Object { $_ }); Leavers = $leavers.Count
        Requested = @($names); Findings = @($Finding); SearchBase = $SearchBase; StaleDays = $StaleDays; PasswordDays = $PasswordDays; ServicePrefix = @($ServicePrefix)
        Properties = @($allProperties | Where-Object { $dropped -notcontains $_ }); ExtraProperties = @($extras)
    }

    $base = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($OutputPath)
    $changes = Compare-WithLastAudit -Folder $base -Run $run -Rows $result.Rows
    $folder = Join-Path $base ("Audit_$($Type)_" + $started.ToString('yyyyMMdd-HHmmss', [Globalization.CultureInfo]::InvariantCulture))
    $suffix = 1
    $target = $folder
    while (Test-Path -LiteralPath $target) { $suffix++; $target = "${folder}_$suffix" }
    $null = New-Item -ItemType Directory -Path $target -Force -ErrorAction Stop

    # Columns that never apply to this type of audit are left out.
    $account = 'Group', 'Access', 'AccessPath', 'LeftOn', 'DisabledOn'
    $unused = @(switch ($Type) {
            { $_ -in 'Group', 'Admin', 'User' } { 'GroupCount', 'LeftOn', 'DisabledOn' }
            'GroupHealth' { 'Group', 'Account', 'AccessPath', 'EmployeeID', 'Services', 'AdminThrough', 'GroupCount', 'Title', 'Department', 'Email', 'LastLogon', 'PasswordSet', 'LeftOn', 'DisabledOn' }
            'Leaver' { 'Group', 'Access', 'AccessPath', 'Services' }
            'Privilege' { 'Group', 'Access', 'LeftOn', 'DisabledOn' }
            'Domain' { 'Account', 'EmployeeID', 'Services', 'AdminThrough', 'GroupCount', 'Title', 'Department', 'Manager', 'Email', 'LastLogon', 'PasswordSet', 'Created', 'Description', 'DN' + $account }
            default { $account }
        })
    if (-not $Framework) { $unused += 'Controls' }
    if ($Type -eq 'Domain') { $labels.Name = 'Setting'; $labels.Status = 'Now' }
    $columns = @($labels.Keys | Where-Object { $dropped -notcontains $_ -and $unused -notcontains $_ }) + @($extras)
    $flat = @($result.Rows | Select-Object *, @{ n = 'Reasons'; e = { @($_.Flags | ForEach-Object { $_.Reason }) -join ' ' } },
        @{ n = 'NextSteps'; e = { @($_.Flags | ForEach-Object { $_.Advice } | Select-Object -Unique) -join ' ' } },
        @{ n = 'Controls'; e = { @($_.Flags | ForEach-Object { $_.Control } | Where-Object { $_ } | Select-Object -Unique) -join '; ' } },
        @{ n = 'FlagCodes'; e = { @($_.Flags | ForEach-Object { $_.Code }) -join '; ' } },
        @{ n = 'AccessPath'; e = { $_.Paths -join ' | ' } })
    foreach ($row in $flat) { foreach ($item in $extras) { $row | Add-Member -NotePropertyName $item -NotePropertyValue $row.Extra[$item] -Force } }

    $checkColumns = 'ReviewedGroup', 'Group', 'ListedInAD', 'Returned', 'ViaPrimaryGroup', 'NotReadable', 'Result', 'Detail'
    Export-SafeCsv -Rows $flat -Path (Join-Path $target 'results.csv') -Columns $columns
    Export-SafeCsv -Rows $result.Checks.ToArray() -Path (Join-Path $target 'completeness.csv') -Columns $checkColumns
    $files = @('results.csv', 'completeness.csv')
    if ($result.Nested.Count) {
        Export-SafeCsv -Rows $result.Nested.ToArray() -Path (Join-Path $target 'nested-groups.csv') -Columns 'ReviewedGroup', 'NestedGroup', 'Path', 'Description'
        $files += 'nested-groups.csv'
    }

    # The workbook: results first, with columns for the reviewer to fill in.
    $wide = @{ Reasons = 46; NextSteps = 46; AccessPath = 44; DN = 50; Description = 34; Name = 24; Group = 26; Services = 34; Email = 28; Level = 10; Kind = 12; Status = 11; GroupCount = 9 }
    $sheetColumns = @($columns | ForEach-Object {
            $width = 16
            if ($wide.ContainsKey($_)) { $width = $wide[$_] }
            $label = $_
            if ($labels.Contains($_)) { $label = $labels[$_] }
            @{ Key = $_; Label = $label; Width = $width }
        })
    $review = @(@{ Key = 'Decision'; Label = 'Decision'; Width = 14 }, @{ Key = 'Reviewer'; Label = 'Reviewer'; Width = 18 }, @{ Key = 'Notes'; Label = 'Notes'; Width = 32 })
    $facts = @(foreach ($key in $run.Keys) { [PSCustomObject]@{ Item = $key; Value = @($run[$key]) -join ', ' } })
    $sheets = @(@{ Name = 'Results'; Columns = @($sheetColumns + $review); Rows = $flat; Decide = 'Keep,Remove,Ask owner' })
    if ($result.Nested.Count) { $sheets += @{ Name = 'Nested groups'; Rows = $result.Nested.ToArray(); Columns = @(@{ Key = 'ReviewedGroup'; Label = 'Audited group'; Width = 28 }, @{ Key = 'NestedGroup'; Label = 'Nested group'; Width = 28 }, @{ Key = 'Path'; Label = 'Path'; Width = 60 }, @{ Key = 'Description'; Label = 'Description'; Width = 40 }) } }
    if ($changes) { $sheets += @{ Name = 'Changes'; Rows = $changes.Items; Columns = @(@{ Key = 'Change'; Label = 'Change'; Width = 16 }, @{ Key = 'Name'; Label = 'Name'; Width = 28 }, @{ Key = 'Group'; Label = 'Access to'; Width = 30 }, @{ Key = 'Detail'; Label = 'Detail'; Width = 40 }) } }
    $sheets += @{ Name = 'Data check'; Rows = $result.Checks.ToArray(); Columns = @(@{ Key = 'Group'; Label = 'Checked'; Width = 30 }, @{ Key = 'ReviewedGroup'; Label = 'Part of'; Width = 30 }, @{ Key = 'ListedInAD'; Label = 'Listed in AD'; Width = 13 }, @{ Key = 'Returned'; Label = 'Read'; Width = 10 }, @{ Key = 'NotReadable'; Label = 'Not readable'; Width = 13 }, @{ Key = 'Result'; Label = 'Result'; Width = 13 }, @{ Key = 'Detail'; Label = 'Detail'; Width = 60 }) }
    $sheets += @{ Name = 'Evidence'; Rows = $facts; Columns = @(@{ Key = 'Item'; Label = 'Item'; Width = 22 }, @{ Key = 'Value'; Label = 'Value'; Width = 80 }) }
    $sheets += @{ Name = 'Queries'; Rows = $context.Queries.ToArray(); Columns = @(@{ Key = 'Purpose'; Label = 'Purpose'; Width = 44 }, @{ Key = 'Filter'; Label = 'LDAP filter'; Width = 90 }, @{ Key = 'Returned'; Label = 'Returned'; Width = 11 }) }
    Export-AuditWorkbook -Sheets $sheets -Path (Join-Path $target 'results.xlsx')

    $data = [ordered]@{
        run = $run; groups = $result.Groups.ToArray(); rows = $result.Rows.ToArray(); checks = $result.Checks.ToArray(); nested = $result.Nested.ToArray()
        queries = $context.Queries.ToArray(); warnings = $result.Warnings.ToArray(); changes = $changes; names = $script:FlagNames
        controls = $(if ($Framework) { @($script:Frameworks[$Framework].Controls | ForEach-Object { @{ Ref = $_.Ref; Text = $_.Text } }) } else { @() })
    }
    Write-ReviewReport -Data $data -Path (Join-Path $target 'report.html')
    [IO.File]::WriteAllText((Join-Path $target 'members.json'), (ConvertTo-Json -InputObject @($result.Members.ToArray()) -Depth 4 -Compress), $script:Utf8)
    $files += 'results.xlsx', 'report.html', 'members.json'

    $high = @($result.Rows | Where-Object { $_.Level -eq 'High' } | ForEach-Object { $_.DN } | Select-Object -Unique).Count
    $accounts = @($result.Rows | ForEach-Object { $_.DN } | Select-Object -Unique).Count
    # Open findings by kind, so a compliance checklist can be filled in without reading every row again.
    $findings = [ordered]@{}
    foreach ($set in @($result.Rows | ForEach-Object { $dn = $_.DN; $_.Flags | Where-Object { $_.Level -in 'High', 'Review' } | ForEach-Object { "$($_.Code)|$dn" } } | Select-Object -Unique | Group-Object { ($_ -split '\|')[0] })) { $findings[$set.Name] = $set.Count }
    $toFix = @($result.Rows | Where-Object { $_.Level -in 'High', 'Review' } | ForEach-Object { $_.DN } | Select-Object -Unique).Count
    $changed = 0
    if ($changes) { $changed = $changes.Items.Count }
    $manifest = [ordered]@{
        run = $run; accounts = $accounts; findings = $findings; toFix = $toFix; changed = $changed; compared = [bool]$changes; high = $high; rowCount = $result.Rows.Count; groups = $result.Groups.ToArray(); warnings = $result.Warnings.ToArray(); queries = $context.Queries.ToArray()
        files = @($files | ForEach-Object { [ordered]@{ Name = $_; Sha256 = Get-FileSha256 (Join-Path $target $_) } })
    }
    $manifestPath = Join-Path $target 'manifest.json'
    [IO.File]::WriteAllText($manifestPath, (ConvertTo-Json -InputObject $manifest -Depth 8), $script:Utf8)
    $hash = Get-FileSha256 $manifestPath
    $null = Add-HistoryRecord -Folder $base -Context @{ Domain = $run.Domain; Demo = $run.Demo } -Type 'Audit' -Summary $titleText -Result $resultText -Detail @{ Kind = $script:AuditTypes[$Type]; Folder = (Split-Path $target -Leaf); Accounts = $accounts; High = $high; ManifestHash = $hash }

    [PSCustomObject]@{
        Changes = $(if ($changes) { $changes.Items.Count } else { 0 }); Type = $Type; Result = $resultText; Groups = $result.Groups.Count; Accounts = $accounts; High = $high; Warnings = $result.Warnings.ToArray()
        Folder = $target; Report = Join-Path $target 'report.html'; Workbook = Join-Path $target 'results.xlsx'; ManifestHash = $hash
    }
}

function Compare-WithLastAudit {
    # Finds the last audit that asked the same question, and lists what is new, gone or worse.
    param([string]$Folder, $Run, $Rows)
    if (-not (Test-Path -LiteralPath $Folder -PathType Container)) { return }
    $question = { param($Item) @($Item.Type, $Item.Domain, $Item.SearchBase, [string]$Item.Demo, (@($Item.Requested) -join '|'), (@($Item.Findings | Where-Object { $_ }) -join '|')) -join '/' }
    $mine = & $question $Run
    foreach ($item in @(Get-ChildItem -LiteralPath $Folder -Directory -Filter "Audit_$($Run.Type)_*" | Sort-Object Name -Descending | Select-Object -First 20)) {
        try {
            $old = ([IO.File]::ReadAllText((Join-Path $item.FullName 'manifest.json'), $script:Utf8) | ConvertFrom-Json).run
            if ((& $question $old) -ne $mine) { continue }
            $before = @{}
            foreach ($line in @(Import-Csv -LiteralPath (Join-Path $item.FullName 'results.csv') -Encoding UTF8)) { $before["$($line.'Group')|$(if ($line.DN) { $line.DN } else { "$($line.Domain): $($line.Name)" })"] = $line }
            $order = @{ OK = 0; Info = 1; Review = 2; High = 3 }
            $now = @{}
            $list = New-Object System.Collections.Generic.List[object]
            foreach ($row in $Rows) {
                $key = "$($row.Group)|$($row.DN)"
                $now[$key] = $true
                $last = $before[$key]
                if (-not $last) { $list.Add([PSCustomObject]@{ Change = 'New'; Name = $row.Name; Group = $row.Group; Detail = "Level: $($row.Level)"; DN = $row.DN }) }
                elseif ($order[$row.Level] -gt [int]$order[[string]$last.Level]) { $list.Add([PSCustomObject]@{ Change = 'Worse'; Name = $row.Name; Group = $row.Group; Detail = "$($last.Level) to $($row.Level)"; DN = $row.DN }) }
                elseif ($order[$row.Level] -lt [int]$order[[string]$last.Level]) { $list.Add([PSCustomObject]@{ Change = 'Better'; Name = $row.Name; Group = $row.Group; Detail = "$($last.Level) to $($row.Level)"; DN = $row.DN }) }
            }
            foreach ($key in $before.Keys) { if (-not $now.ContainsKey($key)) { $list.Add([PSCustomObject]@{ Change = 'Gone'; Name = $before[$key].Name.TrimStart("'"); Group = $before[$key].Group; Detail = "Was $($before[$key].Level)"; DN = $before[$key].DN }) } }
            $rank = 'New', 'Worse', 'Gone', 'Better'
            return [PSCustomObject]@{ Since = [string]$old.Started; Folder = $item.Name; Items = @($list | Sort-Object @{ e = { [array]::IndexOf($rank, $_.Change) } }, Name) }
        }
        catch { Write-Verbose "Skipped $($item.Name): $($_.Exception.Message)" }
    }
}

function Test-AuditPackage {
    <#
    .SYNOPSIS
        Checks that an audit's files have not changed since it was made.
    .PARAMETER Path
        The package folder.
    .PARAMETER ManifestHash
        The manifest hash shown when the audit was made. Without it, someone could change a file and
        the manifest together, so record the hash in your ticket and pass it here.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory, Position = 0)][string]$Path, [Parameter(Position = 1)][string]$ManifestHash)
    $folder = (Resolve-Path -LiteralPath $Path -ErrorAction Stop).ProviderPath
    $manifestPath = Join-Path $folder 'manifest.json'
    if (-not (Test-Path -LiteralPath $manifestPath)) { throw "There is no manifest.json in $folder." }

    $result = 'Not checked (no hash given)'
    if ($ManifestHash) {
        $result = 'Changed'
        if ((Get-FileSha256 $manifestPath) -eq $ManifestHash.Trim()) { $result = 'Unchanged' }
    }
    [PSCustomObject]@{ File = 'manifest.json'; Result = $result }

    $manifest = [IO.File]::ReadAllText($manifestPath, $script:Utf8) | ConvertFrom-Json
    $listed = @{}
    # Plain file names only, so an edited manifest cannot point somewhere else.
    foreach ($file in @($manifest.files)) { if ([string]$file.Name -match '^[a-z-]+\.(csv|xlsx|html|json)$') { $listed[[string]$file.Name] = [string]$file.Sha256 } }
    foreach ($name in @(@('results.csv', 'completeness.csv', 'results.xlsx', 'report.html', 'members.json') + @($listed.Keys) | Select-Object -Unique)) {
        $file = Join-Path $folder $name
        $result = 'Changed'
        if (-not (Test-Path -LiteralPath $file)) { $result = 'Missing' }
        elseif ($listed.ContainsKey($name) -and (Get-FileSha256 $file) -eq $listed[$name]) { $result = 'Unchanged' }
        [PSCustomObject]@{ File = $name; Result = $result }
    }
}
