# The desktop window. It is a page served to this computer only, on a random port, behind a random key.

$script:ReviewFolderPattern = '^Audit_[A-Za-z]+_\d{8}-\d{6}(_\d+)?$'

function New-AppSession {
    param([string[]]$Server, [bool]$Demo, [string]$OutputPath, [bool]$ReadOnly)
    $bytes = New-Object byte[] 24
    $random = [Security.Cryptography.RandomNumberGenerator]::Create()
    $random.GetBytes($bytes)
    $random.Dispose()
    @{
        Key      = [BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant()
        Defaults = @{ server = @($Server | Where-Object { $_ }); demo = $Demo; outputPath = $OutputPath; prefixes = ($script:DefaultServicePrefix -join ', '); readOnly = $ReadOnly }
        ReadOnly = $ReadOnly
        Plans    = @{}
        Connect  = $null
        Reports  = @{}
        Reviews  = @{}
        Leavers  = @()
        Job      = $null
        Lookup   = $null
        Quit     = $false
    }
}

function Get-AppPage {
    param($Session)
    $folder = Join-Path $script:ModuleRoot 'report'
    $read = { param($Name) [IO.File]::ReadAllText((Join-Path $folder $Name), $script:Utf8) }
    $boot = @{
        key = $Session.Key; folder = (Split-Path $script:ModuleRoot -Parent); name = $script:ToolName; version = $script:ToolVersion; defaults = $Session.Defaults; properties = @($script:ReviewProperties); frameworks = @($script:Frameworks.Keys | ForEach-Object { @{ id = $_; name = $script:Frameworks[$_].Name; stale = $script:Frameworks[$_].StaleDays } }); findings = $script:FlagNames; user = Get-RunIdentity; computer = [Environment]::MachineName; shell = [string]$PSVersionTable.PSVersion
    }
    $json = (ConvertTo-Json -InputObject $boot -Depth 5 -Compress).Replace('<', '\u003c')
    $css = Add-ReportFont ((& $read 'report.css') + (& $read 'app.css'))
    (& $read 'app.html').Replace('/*CSS*/', $css).Replace('/*JS*/', (& $read 'app.js')).Replace('/*DATA*/', $json)
}

function Add-AppReport {
    # Reports are served by a random id, never by a path sent from the page.
    param($Session, [string]$Folder, [ValidateSet('Reports', 'Reviews')][string]$Kind = 'Reports')
    foreach ($id in $Session[$Kind].Keys) { if ($Session[$Kind][$id] -eq $Folder) { return $id } }
    $id = [Guid]::NewGuid().ToString('N')
    $Session[$Kind][$id] = $Folder
    $id
}

function Get-AppFolder {
    param($Session, [string]$Id, [string]$Kind = 'Reports')
    $folder = $Session[$Kind][$Id]
    if (-not $folder -or -not (Test-Path -LiteralPath $folder)) { throw 'That is no longer available. Go back to the list and open it again.' }
    $folder
}

function Get-AppLibrary {
    # Saved audits, checklists with their status, and access reviews, in one answer.
    param($Session, [string]$OutputPath)
    $library = Get-AuditLibrary $OutputPath
    $audits = @(Get-AppReviewList -Session $Session -OutputPath $OutputPath)
    $domain = ''; $demo = $false
    if ($Session.Connect) { $places = @(Get-SelectedContext (Get-AuditContext)); $domain = @($places | ForEach-Object { $_.Domain }) -join ', '; $demo = [bool]$places[0].Demo }
    $saved = @(foreach ($item in $library.audits) {
            $last = @($audits | Where-Object { $_.savedId -eq $item.id -and $_.domain -eq $domain -and $_.demo -eq $demo })[0]
            @{ id = $item.id; name = $item.name; every = [int]$item.every; options = $item.options; last = $last; state = Get-RunState $last ([int]$item.every) ([int]$last.toFix) }
        })
    $reviews = @(Get-AppCampaignList -Session $Session -OutputPath $OutputPath)
    @{
        audits = $audits; saved = $saved; domains = @($library.domains); lists = @(Get-ComplianceStatus -Library $library -Audits $audits -Domain $domain -Demo $demo -Reviews $reviews); reviews = $reviews
    }
}

function Get-AppCampaignList {
    param($Session, [string]$OutputPath)
    if (-not (Test-Path -LiteralPath $OutputPath -PathType Container)) { return }
    foreach ($item in @(Get-ChildItem -LiteralPath $OutputPath -Directory | Where-Object { $_.Name -match $script:CampaignPattern } | Sort-Object Name -Descending | Select-Object -First 100)) {
        try { $summary = Get-CampaignSummary $item.FullName; $summary.id = Add-AppReport -Session $Session -Folder $item.FullName -Kind 'Reviews'; $summary }
        catch { Write-Verbose "Skipped $($item.Name): $($_.Exception.Message)" }
    }
}

function Get-AppReviewList {
    param($Session, [string]$OutputPath)
    if (-not $OutputPath -or -not (Test-Path -LiteralPath $OutputPath -PathType Container)) { return }
    Get-ChildItem -LiteralPath $OutputPath -Directory | Where-Object { $_.Name -match $script:ReviewFolderPattern } | Sort-Object { $_.Name -replace '^Audit_[A-Za-z]+_', '' } -Descending | Select-Object -First 200 | ForEach-Object {
        $manifest = Join-Path $_.FullName 'manifest.json'
        if (-not (Test-Path -LiteralPath $manifest)) { return }
        try {
            $data = [IO.File]::ReadAllText($manifest, $script:Utf8) | ConvertFrom-Json
            @{
                id = Add-AppReport -Session $Session -Folder $_.FullName; folder = $_.Name; title = [string]$data.run.Title; started = [string]$data.run.Started
                domain = [string]$data.run.Domain; result = [string]$data.run.Result; type = [string]$data.run.Type; kind = [string]$data.run.TypeName; accounts = [int]$data.accounts; high = [int]$data.high
                toFix = [int]$data.toFix; findings = $data.findings; changed = [int]$data.changed; compared = [bool]$data.compared; demo = [bool]$data.run.Demo; savedId = [string]$data.run.SavedId; framework = [string]$data.run.FrameworkName; pairs = @($data.run.Pairs | Where-Object { $_ }).Count; only = @($data.run.Findings | Where-Object { $_ }); base = [string]$data.run.SearchBase
            }
        }
        catch { Write-Verbose "Skipped $($_.Exception.Message)" }
    }
}

function ConvertTo-AppList {
    param($Value)
    @($Value | Where-Object { $_ } | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
}

function ConvertTo-AppNumber {
    param($Value, [string]$Label)
    $number = 0
    if (-not [int]::TryParse([string]$Value, [ref]$number) -or $number -lt 15 -or $number -gt 3650) { throw "$Label must be a number from 15 to 3650." }
    $number
}

function Resolve-AppFolder {
    param([string]$Path)
    $Path = $Path.Trim()
    if (-not $Path) { throw 'Choose a folder to save in.' }
    if (-not [IO.Path]::IsPathRooted($Path)) { throw 'Give the full path of the folder, such as C:\Audits.' }
    $Path
}

function Start-AppReview {
    # Runs the audit in its own runspace, so the window keeps responding.
    param($Session, $Options)
    if ($Session.Job) { throw 'Wait for the running audit or lookup to finish.' }
    if (-not $Session.Connect) { throw 'Connect to a domain first.' }
    $audit = ConvertTo-AuditOption $Options
    $audit.OutputPath = Resolve-AppFolder ([string]$Options.outputPath)
    if ($audit.Type -eq 'Leaver') {
        if (-not @($Session.Leavers).Count) { throw 'Load the list of leavers from HR first.' }
        $audit.Leaver = @($Session.Leavers)
    }
    Start-AppJob -Session $Session -Command 'New-AuditPackage' -Options $audit
}

function Start-AppLookup {
    param($Session, $Options)
    if ($Session.Job) { throw 'Wait for the running audit or lookup to finish.' }
    if (-not $Session.Connect) { throw 'Connect to a domain first.' }
    $names = @(ConvertTo-AppList $Options.names)
    if (-not $names.Count) { throw 'Add at least one name first.' }
    if ($names.Count -gt 500) { throw 'Look up 500 names or fewer at a time.' }
    $lookup = @{ ExtraProperty = @(ConvertTo-AppList $Options.extra); ServicePrefix = @(ConvertTo-AppList $Options.prefixes) }
    if ($Options.kind -eq 'group') { $lookup.Group = $names } else { $lookup.User = $names }
    $Session.Lookup = $null
    Start-AppJob -Session $Session -Command 'Get-DirectoryLookup' -Options $lookup
}

function Start-AppJob {
    param($Session, [ValidateSet('New-AuditPackage', 'Get-DirectoryLookup')][string]$Command, $Options)
    $connect = @{} + $Session.Connect
    # The demo company lives in memory, so share it. That way demo changes show up in the next audit.
    if ($connect.Demo) { $connect.DemoState = (Get-AuditContext).Shared.DemoState }
    $worker = [PowerShell]::Create()
    $null = $worker.AddScript({
            param($Module, $Connect, $Command, $Options)
            $ErrorActionPreference = 'Stop'
            Import-Module $Module -Force
            $null = Connect-AuditDirectory @Connect
            & $Command @Options
        }).AddArgument((Join-Path $script:ModuleRoot 'FyzAudit.psd1')).AddArgument($connect).AddArgument($Command).AddArgument($Options)
    $Session.Job = @{ Worker = $worker; Handle = $worker.BeginInvoke(); Command = $Command }
}

function Get-AppReviewStatus {
    param($Session)
    $job = $Session.Job
    if (-not $job) { return @{ state = 'idle' } }
    if (-not $job.Handle.IsCompleted) {
        $status = 'Connecting'; $percent = 0
        $progress = $job.Worker.Streams.Progress
        if ($progress.Count) {
            $last = $progress[$progress.Count - 1]
            if ($last.Activity -in 'Audit', 'Look up') { $status = $last.StatusDescription; $percent = [Math]::Max(0, $last.PercentComplete) }
        }
        return @{ state = 'running'; status = $status; percent = $percent }
    }
    $Session.Job = $null
    try {
        $package = @($job.Worker.EndInvoke($job.Handle))[-1]
        if (-not $package) { throw 'It stopped before it finished.' }
        if ($job.Command -eq 'Get-DirectoryLookup') {
            $Session.Lookup = $package
            return @{ state = 'done'; lookup = $package }
        }
        @{
            state = 'done'; type = $package.Type; id = Add-AppReport -Session $Session -Folder $package.Folder; folder = $package.Folder; hash = $package.ManifestHash; result = $package.Result
        }
    }
    catch {
        $problem = $_.Exception
        while ($problem.InnerException) { $problem = $problem.InnerException }
        @{ state = 'failed'; message = $problem.Message }
    }
    finally { $job.Worker.Dispose() }
}

function Invoke-AppAction {
    # Every request the page can make. Anything not listed here is refused.
    param($Session, [string]$Action, $Body)
    switch ($Action) {
        'ping' { return @{ ok = $true } }
        'connect' {
            $connect = @{}
            $domains = @(ConvertTo-AppList $Body.domains)
            if ($Body.demo) { $connect.Demo = $true }
            if ($domains.Count) { $connect.Server = $domains }
            $Session.Connect = $null
            $found = Connect-AuditDirectory @connect
            # Later jobs use the same list, so a domain that is down stays visible in every result.
            $Session.Connect = $connect
            # A quick look at some accounts, so a person without enough rights is told before they trust a result.
            $hidden = 0
            foreach ($place in @(Get-SelectedContext (Get-AuditContext))) { try { $hidden += Get-HiddenAccountCount -Context $place -Limit 100 } catch { Write-Verbose $_.Exception.Message } }
            return @{ hidden = $hidden; advice = $(if ($hidden) { Get-HiddenAdvice } else { '' }); limited = Test-LimitedToken; domain = $found.Domain; server = $found.DomainController; demo = $found.Demo; domains = @($found.Domains) }
        }
        'finddomains' { $null = Get-AppContext $Session; return @{ found = @(Find-AuditDomain) } }
        'library' { return Get-AppLibrary -Session $Session -OutputPath (Resolve-AppFolder ([string]$Body.outputPath)) }
        'savedomains' {
            $folder = Resolve-AppFolder ([string]$Body.outputPath)
            $library = Get-AuditLibrary $folder
            $library.domains = @(ConvertTo-AppList $Body.domains)
            Save-AuditLibrary $folder $library
            return @{ ok = $true }
        }
        'saveaudit' {
            $options = $Body.audit.options
            # Checked now, so a saved audit cannot fail later because of a wrong setting.
            $null = ConvertTo-AuditOption $options
            $item = @{ id = [string]$Body.audit.id; name = ([string]$Body.audit.name).Trim(); every = ConvertTo-DayCount $Body.audit.every 0; options = $options }
            return @{ id = Set-LibraryItem -Folder (Resolve-AppFolder ([string]$Body.outputPath)) -Kind 'audits' -Item $item }
        }
        'savechecklist' {
            $controls = @($Body.checklist.controls | Where-Object { $_ -and ([string]$_.text).Trim() } | ForEach-Object { @{ ref = ([string]$_.ref).Trim(); text = ([string]$_.text).Trim(); audit = [string]$_.audit; every = ConvertTo-DayCount $_.every 0 } })
            if (-not $controls.Count) { throw 'Add at least one requirement.' }
            $item = @{ id = [string]$Body.checklist.id; name = ([string]$Body.checklist.name).Trim(); note = ([string]$Body.checklist.note).Trim(); controls = $controls }
            return @{ id = Set-LibraryItem -Folder (Resolve-AppFolder ([string]$Body.outputPath)) -Kind 'checklists' -Item $item }
        }
        'deleteitem' {
            $kind = 'audits'
            if ($Body.kind -eq 'checklists') { $kind = 'checklists' }
            Remove-LibraryItem -Folder (Resolve-AppFolder ([string]$Body.outputPath)) -Kind $kind -Id ([string]$Body.id)
            return @{ ok = $true }
        }
        'exportchecklist' {
            $folder = Resolve-AppFolder ([string]$Body.outputPath)
            $list = @((Get-AppLibrary -Session $Session -OutputPath $folder).lists | Where-Object { $_.id -eq [string]$Body.id })[0]
            if (-not $list) { throw 'That checklist no longer exists.' }
            $words = @{ Never = 'Not checked yet'; Due = 'Out of date'; Incomplete = 'Data incomplete'; Findings = 'Open findings'; Good = 'Nothing open' }
            $rows = @($list.controls | ForEach-Object { [PSCustomObject]@{ Ref = $_.ref; Text = $_.text; State = $words[$_.state]; Open = $_.open; Audit = (@($_.last.title, $_.review.title) | Where-Object { $_ }) -join '; '; On = $_.last.started; Domain = $_.last.domain; Folder = $_.last.folder } })
            $sheet = @{ Name = 'Evidence list'; Rows = $rows; Columns = @(@{ Key = 'Ref'; Label = 'Control'; Width = 20 }, @{ Key = 'Text'; Label = 'What it asks'; Width = 60 }, @{ Key = 'State'; Label = 'Status'; Width = 18 }, @{ Key = 'Open'; Label = 'Open findings'; Width = 15 }, @{ Key = 'Audit'; Label = 'Evidence'; Width = 40 }, @{ Key = 'On'; Label = 'Collected'; Width = 24 }, @{ Key = 'Domain'; Label = 'Domain'; Width = 30 }, @{ Key = 'Folder'; Label = 'Folder'; Width = 34 }) }
            $Session.Exported = Join-Path $folder ("Compliance_$((Get-SafeFileName $list.name) -replace ' ', '-')_" + [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss', [Globalization.CultureInfo]::InvariantCulture) + '.xlsx')
            Export-AuditWorkbook -Sheets @($sheet) -Path $Session.Exported
            return @{ file = $Session.Exported }
        }
        'readleavers' {
            $list = ConvertTo-LeaverList -Rows @(Read-ListRow -Bytes ([Convert]::FromBase64String([string]$Body.data)) -Name ([string]$Body.name)) -DateOrder ([string]$Body.order)
            $Session.Leavers = $list.People
            return @{
                count = @($list.People).Count; order = $list.Order; unsure = $list.Unsure; slashed = $list.Slashed; unread = $list.Unread; noDate = $list.NoDate; idColumn = $list.IdColumn; dateColumn = $list.DateColumn
                sample = @($list.People | Select-Object -First 4 | ForEach-Object { @{ id = $_.Id; name = $_.Name; left = Format-AuditDate $_.Left } })
            }
        }
        'readnames' {
            $kind = 'user'
            if ($Body.kind -eq 'group') { $kind = 'group' }
            $list = ConvertTo-NameList -Rows @(Read-ListRow -Bytes ([Convert]::FromBase64String([string]$Body.data)) -Name ([string]$Body.name)) -Kind $kind
            return @{ names = @($list.Names); column = $list.Column }
        }
        'object' { return Get-ObjectCard -Context (Get-AppContext $Session) -Identity ([string]$Body.dn) }
        'duedate' { Set-CampaignDue -Folder (Get-AppFolder $Session ([string]$Body.id) 'Reviews') -Due ([string]$Body.due); return @{ ok = $true } }
        'handover' { return @{ message = Set-CampaignReviewer -Context (Get-AppContext $Session) -Folder (Get-AppFolder $Session ([string]$Body.id) 'Reviews') -Id @(ConvertTo-AppList $Body.items) -ReviewerDN ([string]$Body.to) } }
        'openaudits' {
            $folder = Resolve-AppFolder ([string]$Body.outputPath)
            $null = [IO.Directory]::CreateDirectory($folder)
            Invoke-Item -LiteralPath $folder
            return @{ ok = $true }
        }
        'startreview' {
            $folder = New-AccessCampaign -Context (Get-AppContext $Session) -AuditFolder (Get-AppFolder $Session ([string]$Body.audit)) -OutputPath (Resolve-AppFolder ([string]$Body.outputPath)) -By ([string]$Body.by) -Fallback ([string]$Body.fallback) -Due ([string]$Body.due) -Title ([string]$Body.title)
            return @{ id = Add-AppReport -Session $Session -Folder $folder -Kind 'Reviews' }
        }
        'review' {
            $folder = Get-AppFolder $Session ([string]$Body.id) 'Reviews'
            return @{ summary = Get-CampaignSummary $folder; items = @((Read-JsonFile (Join-Path $folder 'review.json')).Items) }
        }
        'decide' { Set-CampaignDecision -Folder (Get-AppFolder $Session ([string]$Body.id) 'Reviews') -Id @(ConvertTo-AppList $Body.items) -Decision ([string]$Body.decision) -Comment ([string]$Body.comment); return @{ ok = $true } }
        'takeanswers' { return @{ message = Import-CampaignAnswer -Folder (Get-AppFolder $Session ([string]$Body.id) 'Reviews') -Bytes ([Convert]::FromBase64String([string]$Body.data)) -Name ([string]$Body.name) } }
        'checkremovals' { Update-CampaignProof -Context (Get-AppContext $Session) -Folder (Get-AppFolder $Session ([string]$Body.id) 'Reviews'); return @{ ok = $true } }
        'signreview' { Complete-AccessCampaign -Context (Get-AppContext $Session) -Folder (Get-AppFolder $Session ([string]$Body.id) 'Reviews') -Note ([string]$Body.note); return @{ ok = $true } }
        'openreview' { Invoke-Item -LiteralPath (Get-AppFolder $Session ([string]$Body.id) 'Reviews'); return @{ ok = $true } }
        'search' {
            $text = ([string]$Body.text).Trim()
            if ($text.Length -lt 2) { return @{ found = @() } }
            $context = Get-AppContext $Session
            if ($Body.kind -eq 'user') { return @{ found = @(Find-DirectoryUser -Context $context -Text $text | Select-Object -First 25) } }
            return @{ found = @(Find-DirectoryGroup -Context $context -Text $text | Select-Object -First 25) }
        }
        'resolve' {
            $context = Get-AppContext $Session
            $found = foreach ($name in @($Body.names | Select-Object -First 500)) {
                try {
                    if ($Body.kind -eq 'user') {
                        $user = Get-DirectoryAccount -Context $context -Identity ([string]$name)
                        $label = $user.DisplayName
                        if (-not $label) { $label = $user.Name }
                        @{ input = [string]$name; found = $true; DN = $user.DN; Name = $label; Description = $user.Account; note = '' }
                    }
                    else {
                        $group = Get-DirectoryGroup -Context $context -Identity ([string]$name)
                        $count = @($group.Members).Count
                        @{ input = [string]$name; found = $true; DN = $group.DN; Name = $group.Name; Description = $group.Description; note = "$count direct member$(if ($count -ne 1) { 's' })" }
                    }
                }
                catch { @{ input = [string]$name; found = $false; Name = [string]$name } }
            }
            return @{ found = @($found) }
        }
        'run' { Start-AppReview -Session $Session -Options $Body; return @{ ok = $true } }
        'lookup' { Start-AppLookup -Session $Session -Options $Body; return @{ ok = $true } }
        'exportlookup' {
            if (-not $Session.Lookup) { throw 'Look something up first.' }
            $format = 'xlsx'
            if ($Body.format -eq 'csv') { $format = 'csv' }
            $Session.Exported = Export-DirectoryLookup -Context (Get-AppContext $Session) -Lookup $Session.Lookup -Choices $Body.sets -Format $format -Folder (Resolve-AppFolder ([string]$Body.outputPath))
            return @{ file = $Session.Exported }
        }
        'openexport' {
            # Only the file this window just saved, never a path from the page.
            if (-not $Session.Exported) { throw 'Export something first.' }
            Invoke-Item -LiteralPath $Session.Exported
            return @{ ok = $true }
        }
        'status' { return Get-AppReviewStatus -Session $Session }
        'cancel' {
            if ($Session.Job) { $job = $Session.Job; $Session.Job = $null; $null = $job.Worker.BeginStop($null, $null) }
            return @{ ok = $true }
        }
        'verify' {
            $folder = Get-AppFolder $Session ([string]$Body.id)
            return @{ files = @(Test-AuditPackage -Path $folder -ManifestHash ([string]$Body.hash)) }
        }
        'openfolder' {
            $folder = Get-AppFolder $Session ([string]$Body.id)
            Invoke-Item -LiteralPath $folder
            return @{ ok = $true }
        }
        'openworkbook' {
            $folder = Get-AppFolder $Session ([string]$Body.id)
            Invoke-Item -LiteralPath (Join-Path $folder 'results.xlsx')
            return @{ ok = $true }
        }
        'members' {
            $folder = Get-AppFolder $Session ([string]$Body.id)
            $run = ([IO.File]::ReadAllText((Join-Path $folder 'manifest.json'), $script:Utf8) | ConvertFrom-Json).run
            $members = [IO.File]::ReadAllText((Join-Path $folder 'members.json'), $script:Utf8) | ConvertFrom-Json
            return @{ title = [string]$run.Title; type = [string]$run.Type; domain = [string]$run.Domain; started = [string]$run.Started; members = @($members | ForEach-Object { $_ }) }
        }
        'plan' {
            Assert-AppCanChange $Session
            $context = Get-AppContext $Session
            $wanted = foreach ($item in @($Body.items)) {
                if ($item.Action -eq 'RemoveAll') {
                    foreach ($group in @(Get-DirectoryParentGroup -Context $context -DN ([string]$item.DN))) { @{ Action = 'Remove'; Name = $item.Name; DN = $item.DN; Group = $group.Name; GroupDN = $group.DN } }
                }
                else { $item }
            }
            if (-not @($wanted).Count) { throw 'There are no direct group memberships left to remove.' }
            $plans = @(New-ChangePlan -Context $context -Items @($wanted))
            $id = [Guid]::NewGuid().ToString('N')
            $Session.Plans.Clear()
            $Session.Plans[$id] = $plans
            return @{ id = $id; user = Get-RunIdentity; items = $plans }
        }
        'apply' {
            Assert-AppCanChange $Session
            $context = Get-AppContext $Session
            # A plan can be used once, and only exactly as it was shown.
            $plans = $Session.Plans[[string]$Body.id]
            if (-not $plans) { throw 'These changes were already made or have expired. Check them again.' }
            if (-not ([string]$Body.reason).Trim()) { throw 'Give a reason or ticket number.' }
            $folder = Resolve-AppFolder ([string]$Body.outputPath)
            $Session.Plans.Clear()
            return @{ results = @(Invoke-ChangePlan -Context $context -Plans $plans -Reason ([string]$Body.reason) -HistoryFolder $folder) }
        }
        'history' {
            $history = Get-AuditHistory -Path (Resolve-AppFolder ([string]$Body.outputPath))
            return @{ intact = $history.Intact; records = @($history.Records | Select-Object -First 1000); total = $history.Records.Count }
        }
        'exporthistory' {
            $folder = Resolve-AppFolder ([string]$Body.outputPath)
            $rows = @((Get-AuditHistory -Path $folder).Records | Select-Object Time, User, Computer, Domain, Type, Summary, Result, @{ n = 'Reason'; e = { $_.Detail.Reason } }, @{ n = 'Message'; e = { $_.Detail.Message } }, @{ n = 'Object'; e = { $_.Detail.DN } }, @{ n = 'GroupDN'; e = { $_.Detail.GroupDN } })
            if (-not $rows.Count) { throw 'There is no history to export yet.' }
            $columns = @(foreach ($pair in @('Time', 24), @('User', 22), @('Computer', 16), @('Domain', 20), @('Type', 16), @('Summary', 50), @('Result', 14), @('Reason', 30), @('Message', 40), @('Object', 50), @('GroupDN', 50)) { @{ Key = $pair[0]; Label = $pair[0]; Width = $pair[1] } })
            $file = Join-Path $folder ('History_' + [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss', [Globalization.CultureInfo]::InvariantCulture) + '.xlsx')
            Export-AuditWorkbook -Sheets @(@{ Name = 'History'; Columns = $columns; Rows = $rows }) -Path $file
            return @{ file = $file }
        }
        'quit' { $Session.Quit = $true; return @{ ok = $true } }
    }
    throw "Unknown action '$Action'."
}

function Assert-AppCanChange {
    param($Session)
    if ($Session.ReadOnly) { throw 'The tool was started in read-only mode, so changes are off.' }
    if ($Session.Job) { throw 'Wait for the running audit to finish.' }
}

function Get-AppContext {
    param($Session)
    if (-not $Session.Connect) { throw 'Connect to a domain first.' }
    Get-AuditContext
}

function Send-AppResponse {
    param($Response, [int]$Code, [string]$Type, [string]$Text, [string]$Policy = "default-src 'none'; frame-ancestors 'none'")
    $bytes = $script:Utf8.GetBytes($Text)
    $Response.StatusCode = $Code
    $Response.ContentType = "$Type; charset=utf-8"
    $Response.Headers['Cache-Control'] = 'no-store'
    $Response.Headers['X-Content-Type-Options'] = 'nosniff'
    $Response.Headers['Referrer-Policy'] = 'no-referrer'
    $Response.Headers['Content-Security-Policy'] = $Policy
    $Response.ContentLength64 = $bytes.Length
    $Response.OutputStream.Write($bytes, 0, $bytes.Length)
    $Response.Close()
}

function Invoke-AppRequest {
    param($Session, $Context)
    $request = $Context.Request
    $response = $Context.Response
    $path = $request.Url.AbsolutePath
    if ($request.HttpMethod -eq 'GET' -and $path -eq '/' -and $request.QueryString['key'] -ceq $Session.Key) {
        $policy = "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; font-src data:; img-src data:; connect-src 'self'; frame-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"
        return Send-AppResponse $response 200 'text/html' (Get-AppPage -Session $Session) $policy
    }
    if ($request.HttpMethod -eq 'GET' -and $path -match '^/report/([0-9a-f]{32})$' -and $Session.Reports.ContainsKey($Matches[1])) {
        $file = Join-Path $Session.Reports[$Matches[1]] 'report.html'
        if (Test-Path -LiteralPath $file) {
            # Sandboxed: a saved report cannot reach the app, the key or the network.
            $policy = "sandbox allow-scripts allow-modals; default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; font-src data:; frame-ancestors 'self'"
            return Send-AppResponse $response 200 'text/html' ([IO.File]::ReadAllText($file, $script:Utf8)) $policy
        }
    }
    if ($request.HttpMethod -eq 'POST' -and $path -match '^/api/([a-z]+)$' -and $request.Headers['X-App-Key'] -ceq $Session.Key) {
        $action = $Matches[1]
        if ($request.ContentLength64 -lt 0 -or $request.ContentLength64 -gt 12MB) { return Send-AppResponse $response 413 'application/json' '{"error":"That request is too large."}' }
        $code = 200
        try {
            $reader = New-Object IO.StreamReader($request.InputStream, $script:Utf8)
            $body = $reader.ReadToEnd() | ConvertFrom-Json
            $result = Invoke-AppAction -Session $Session -Action $action -Body $body
        }
        catch { $code = 400; $result = @{ error = $_.Exception.Message } }
        return Send-AppResponse $response $code 'application/json' (ConvertTo-Json -InputObject $result -Depth 9 -Compress)
    }
    Send-AppResponse $response 404 'text/plain' 'Not found'
}

function Open-AppWindow {
    # Edge and Chrome can show a page as a plain window, without tabs or an address bar.
    param([string]$Address)
    foreach ($root in ${env:ProgramFiles(x86)}, $env:ProgramFiles, $env:LOCALAPPDATA) {
        if (-not $root) { continue }
        foreach ($name in 'Microsoft\Edge\Application\msedge.exe', 'Google\Chrome\Application\chrome.exe') {
            $browser = Join-Path $root $name
            if (Test-Path -LiteralPath $browser) { Start-Process -FilePath $browser -ArgumentList "--app=$Address", '--window-size=1360,900'; return }
        }
    }
    Start-Process $Address
}
