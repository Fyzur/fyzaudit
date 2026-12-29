# What people keep for next time: audits to run again, their own compliance checklists, and their domains.
# It is one readable file in the audit folder. It holds names and settings, never passwords.

$script:LibraryName = 'library.json'

function Read-JsonFile {
    param([string]$Path)
    [IO.File]::ReadAllText($Path, $script:Utf8) | ConvertFrom-Json
}

function Write-JsonFile {
    # Writes next to the file and swaps it in, so a crash cannot leave half a file behind.
    param([string]$Path, $Value)
    $temp = "$Path.new"
    [IO.File]::WriteAllText($temp, (ConvertTo-Json -InputObject $Value -Depth 10), $script:Utf8)
    if (Test-Path -LiteralPath $Path) { [IO.File]::Replace($temp, $Path, [NullString]::Value) } else { [IO.File]::Move($temp, $Path) }
}

function Get-AuditLibrary {
    param([string]$Folder)
    $file = Join-Path $Folder $script:LibraryName
    $library = @{ domains = @(); audits = @(); checklists = @() }
    if (Test-Path -LiteralPath $file) {
        try { $saved = Read-JsonFile $file } catch { throw "Your saved audits could not be read. The file may be damaged: $file" }
        foreach ($key in @($library.Keys)) { $library[$key] = @($saved.$key | Where-Object { $_ }) }
    }
    $library
}

function Save-AuditLibrary {
    param([string]$Folder, $Library)
    $null = [IO.Directory]::CreateDirectory($Folder)
    Write-JsonFile -Path (Join-Path $Folder $script:LibraryName) -Value ([ordered]@{ domains = @($Library.domains); audits = @($Library.audits); checklists = @($Library.checklists) })
}

function Set-LibraryItem {
    # Adds an item, or replaces the one with the same id.
    param([string]$Folder, [ValidateSet('audits', 'checklists')][string]$Kind, $Item)
    $library = Get-AuditLibrary $Folder
    if (-not ([string]$Item.name).Trim()) { throw 'Give it a name.' }
    if (@($library[$Kind] | Where-Object { $_.id -ne $Item.id -and $_.name -eq $Item.name }).Count) { throw "You already have one called $($Item.name)." }
    if (-not $Item.id) { $Item.id = [Guid]::NewGuid().ToString('N'); $library[$Kind] = @($library[$Kind]) + $Item }
    else { $library[$Kind] = @($library[$Kind] | ForEach-Object { if ($_.id -eq $Item.id) { $Item } else { $_ } }) }
    Save-AuditLibrary $Folder $library
    $Item.id
}

function Remove-LibraryItem {
    param([string]$Folder, [ValidateSet('audits', 'checklists')][string]$Kind, [string]$Id)
    $library = Get-AuditLibrary $Folder
    if ($Kind -eq 'audits') {
        $used = @($library.checklists | Where-Object { @($_.controls | Where-Object { $_.audit -eq $Id }).Count } | ForEach-Object { $_.name })
        if ($used.Count) { throw "This audit answers a requirement in $($used -join ', '). Take it out of there first." }
    }
    $library[$Kind] = @($library[$Kind] | Where-Object { $_.id -ne $Id })
    Save-AuditLibrary $Folder $library
}

function ConvertTo-DayCount {
    param($Value, [int]$Default)
    $number = 0
    if (-not [int]::TryParse([string]$Value, [ref]$number)) { return $Default }
    [Math]::Min(3650, [Math]::Max(0, $number))
}

function ConvertTo-AuditOption {
    # Turns saved or typed choices into the options of New-AuditPackage. Only the ones listed here are used.
    param($Options)
    $audit = @{
        Type = [string]$Options.type; Title = [string]$Options.title
        StaleDays = ConvertTo-AppNumber $Options.staleDays 'Days without sign-in'; PasswordDays = ConvertTo-AppNumber $Options.passwordDays 'Password age'
        ServicePrefix = @(ConvertTo-AppList $Options.prefixes); Property = @(ConvertTo-AppList $Options.properties); ExtraProperty = @(ConvertTo-AppList $Options.extra)
        SearchBase = [string]$Options.searchBase; IncludeNeverExpires = [bool]$Options.neverExpires; Framework = [string]$Options.framework; Finding = @(ConvertTo-AppList $Options.findings)
    }
    if ($Options.include) { $audit.Include = [string]$Options.include }
    if ($audit.Type -eq 'Group') { $audit.Group = @(ConvertTo-AppList $Options.names) }
    if ($audit.Type -eq 'User') { $audit.User = @(ConvertTo-AppList $Options.names) }
    if ($audit.Type -eq 'Leaver') { $audit.GraceDays = ConvertTo-DayCount $Options.graceDays 1 }
    if ($audit.Type -eq 'Privilege') { $audit.Pair = @(ConvertTo-AppList $Options.pairs); $audit.SkipCompare = [bool]$Options.skipCompare }
    if ($Options.savedId) { $audit.SavedId = [string]$Options.savedId }
    $audit
}

function Get-DateAge {
    # Whole days since a date written as yyyy-MM-dd..., or -1 if it cannot be read.
    param([string]$Text)
    $when = [DateTime]::MinValue
    if ($Text.Length -lt 10 -or -not [DateTime]::TryParseExact($Text.Substring(0, 10), 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]'AssumeUniversal, AdjustToUniversal', [ref]$when)) { return -1 }
    [int]([DateTime]::UtcNow.Date - $when.Date).TotalDays
}

function Get-RunState {
    # How a requirement or saved audit stands, from the latest audit that answers it.
    param($Audit, [int]$Every, [int]$Open)
    if (-not $Audit) { return 'Never' }
    if ($Every -and (Get-DateAge $Audit.started) -gt $Every) { return 'Due' }
    if ($Audit.result -ne 'Complete') { return 'Incomplete' }
    if ($Open) { return 'Findings' }
    'Good'
}

function Get-ComplianceStatus {
    # Works only from audits saved on disk, so every line can be traced to its evidence.
    param($Library, $Audits, [string]$Domain, [bool]$Demo, $Reviews)
    # Demo results never count as evidence for a real domain.
    $mine = @($Audits | Where-Object { $_.domain -eq $Domain -and $_.demo -eq $Demo })
    $signedOff = @($Reviews | Where-Object { $_.signed -and $_.domain -eq $Domain -and $_.demo -eq $Demo })[0]
    foreach ($key in $script:Frameworks.Keys) {
        $frame = $script:Frameworks[$key]
        $controls = @(foreach ($control in $frame.Controls) {
                # Conflicting duties can only be checked once someone has said which groups conflict.
                # An audit limited to one OU, or to other findings, did not check everything this asks.
                $codes = @($control.Codes -split ' ')
                $last = @($mine | Where-Object { $only = @($_.only | Where-Object { $_ }); $_.type -eq $control.Type -and (-not $control.Pairs -or $_.pairs) -and -not $_.base -and (-not $only.Count -or -not @($codes | Where-Object { $only -notcontains $_ }).Count) })[0]
                $open = 0
                if ($last) { foreach ($code in $control.Codes -split ' ') { $open += [int]$last.findings.$code } }
                $review = $null
                if ($control.Review -and $signedOff -and (Get-DateAge $signedOff.signed.On) -le $frame.FreshDays) { $review = $signedOff }
                @{ ref = $control.Ref; text = $control.Text; type = $control.Type; review = $review; pairs = [bool]$control.Pairs; audit = ''; every = $frame.FreshDays; last = $last; open = $open; state = Get-RunState $last $frame.FreshDays $open }
            })
        @{ id = $key; name = $frame.Name; note = $frame.Note; own = $false; stale = $frame.StaleDays; controls = $controls }
    }
    foreach ($checklist in $Library.checklists) {
        $controls = @(foreach ($control in @($checklist.controls | Where-Object { $_ })) {
                $saved = @($Library.audits | Where-Object { $_.id -eq $control.audit })[0]
                $last = $null
                if ($saved) { $last = @($mine | Where-Object { $_.savedId -eq $saved.id })[0] }
                $open = 0
                if ($last) { $open = $last.toFix }
                @{ ref = [string]$control.ref; text = [string]$control.text; type = [string]$saved.options.type; audit = [string]$control.audit; auditName = [string]$saved.name; every = [int]$control.every; last = $last; open = $open; state = Get-RunState $last ([int]$control.every) $open }
            })
        @{ id = [string]$checklist.id; name = [string]$checklist.name; note = [string]$checklist.note; own = $true; stale = 90; controls = $controls }
    }
}
