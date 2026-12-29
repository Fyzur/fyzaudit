# Access reviews: who should decide on each membership, their answers, and proof that removals happened.
# A review is a folder. review.json holds its state, and Send holds one workbook for each reviewer.

$script:CampaignPattern = '^Review_\d{8}-\d{6}(_\d+)?$'

function Get-SafeFileName {
    param([string]$Text)
    $name = ($Text -replace '[^\p{L}\p{Nd} ._-]', '').Trim(' .')
    if (-not $name) { $name = 'Reviewer' }
    $name.Substring(0, [Math]::Min(60, $name.Length)).Trim(' .')
}

function New-AccessCampaign {
    param($Context, [string]$AuditFolder, [string]$OutputPath, [ValidateSet('Manager', 'Owner')][string]$By, [string]$Fallback, [string]$Due, [string]$Title)
    $audit = Read-JsonFile (Join-Path $AuditFolder 'manifest.json')
    # Assigned first: Windows PowerShell passes a JSON list on as one item otherwise.
    $members = Read-JsonFile (Join-Path $AuditFolder 'members.json')
    $members = @($members | ForEach-Object { $_ } | Where-Object { $_.GroupDN })
    if (-not $members.Count) { throw 'This audit has no group memberships to review. Use a group, user or admin rights audit.' }
    $Fallback = $Fallback.Trim()
    if (-not $Fallback) { throw 'Say who decides when there is no manager or owner.' }
    if ((Get-DateAge $Due) -gt 0 -or $Due -notmatch '^\d{4}-\d{2}-\d{2}$') { throw 'Choose a due date that has not passed.' }
    if (-not $Title.Trim()) { $Title = "Access review of $([string]$audit.run.Title)" }
    if (-not [string]$audit.run.Title -and $Title -match ' of $') { $Title = "Access review from $([string]$audit.run.TypeName)" }
    $reviewers = @{}
    $wanted = @($members | ForEach-Object { if ($By -eq 'Owner' -and $_.OwnerDN) { $_.OwnerDN } elseif ($By -eq 'Manager') { $_.ManagerDN } } | Where-Object { $_ } | Select-Object -Unique)
    if ($wanted.Count) { foreach ($person in @(Get-DirectoryAccountSet -Context $Context -DN $wanted)) { $reviewers[$person.DN] = $person } }
    $number = 0
    $items = @(foreach ($member in $members) {
            $number++
            $dn = [string]$member.ManagerDN
            if ($By -eq 'Owner') { $dn = [string]$member.OwnerDN }
            $person = $null
            if ($dn) { $person = $reviewers[$dn] }
            $name = $Fallback; $mail = ''; $note = ''
            # Nobody reviews their own access, and a disabled account cannot answer.
            if ($person -and $person.DN -eq $member.DN) { $note = 'Would have reviewed their own access' }
            elseif ($person -and $person.Control -band 2) { $note = "$($person.Name) is disabled" }
            elseif ($person -and $person.Class -eq 'group') { $note = 'Owned by a group' }
            elseif ($person) { $name = $person.DisplayName; if (-not $name) { $name = $person.Name }; $mail = $person.Email }
            else { $note = "No $($By.ToLowerInvariant()) recorded" }
            [PSCustomObject][ordered]@{
                Id = '{0:00000}' -f $number; Name = [string]$member.Name; Account = [string]$member.Account; Kind = [string]$member.Kind; DN = [string]$member.DN; Group = [string]$member.Group; GroupDN = [string]$member.GroupDN
                Level = [string]$member.Level; Why = [string]$member.Why; Reviewer = $name; Email = $mail; Note = $note; Decision = ''; Comment = ''; DecidedBy = ''; DecidedOn = ''; Removed = ''; CheckedOn = ''
            }
        })
    $base = Join-Path $OutputPath ('Review_' + [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss', [Globalization.CultureInfo]::InvariantCulture))
    $folder = $base
    $copy = 1
    while (Test-Path -LiteralPath $folder) { $copy++; $folder = "${base}_$copy" }
    $null = [IO.Directory]::CreateDirectory((Join-Path $folder 'Send'))
    $campaign = [PSCustomObject][ordered]@{
        Code = [Guid]::NewGuid().ToString('N').Substring(0, 12); Title = $Title.Trim(); Domain = [string]$audit.run.Domain; Demo = [bool]$audit.run.Demo; By = $By; Fallback = $Fallback; Due = $Due
        Started = Format-AuditDate ([DateTime]::UtcNow) -Time; StartedBy = Get-RunIdentity; Audit = Split-Path $AuditFolder -Leaf; AuditHash = Get-FileSha256 (Join-Path $AuditFolder 'manifest.json'); Files = @(); Signed = $null; Items = $items
    }
    Export-CampaignSheet -Campaign $campaign -Folder $folder
    Write-JsonFile (Join-Path $folder 'review.json') $campaign
    $null = Add-HistoryRecord -Folder $OutputPath -Context @{ Domain = $campaign.Domain; Demo = $campaign.Demo } -Type 'Review' -Summary "Started $($campaign.Title)" -Result 'Started' -Detail @{ Folder = Split-Path $folder -Leaf; Items = $items.Count; Code = $campaign.Code }
    $folder
}

function Export-CampaignSheet {
    # One workbook for each reviewer, holding only the people they decide on.
    param($Campaign, [string]$Folder)
    $used = @{}
    foreach ($set in @($Campaign.Items | Group-Object Reviewer, Email)) {
        $first = $set.Group[0]
        $name = Get-SafeFileName $first.Reviewer
        $file = $name
        $copy = 1
        while ($used.ContainsKey($file)) { $copy++; $file = "$name $copy" }
        $used[$file] = $true
        $columns = @(
            @{ Key = 'Decision'; Label = 'Decision'; Width = 14 }, @{ Key = 'Comment'; Label = 'Comment'; Width = 30 }, @{ Key = 'Name'; Label = 'Name'; Width = 26 }, @{ Key = 'Account'; Label = 'Account'; Width = 18 }, @{ Key = 'Kind'; Label = 'Type'; Width = 12 }
            @{ Key = 'Group'; Label = 'Access to'; Width = 30 }, @{ Key = 'Level'; Label = 'Level'; Width = 10 }, @{ Key = 'Why'; Label = 'Worth knowing'; Width = 60 }, @{ Key = 'Id'; Label = 'Item'; Width = 9 }, @{ Key = 'Code'; Label = 'Review'; Width = 15 }
        )
        $rows = @($set.Group | Sort-Object @{ e = { [array]::IndexOf(@('High', 'Review', 'Info', 'OK'), $_.Level) } }, Name | Select-Object *, @{ n = 'Code'; e = { $Campaign.Code } })
        $help = @(
            [PSCustomObject]@{ Text = "$($Campaign.Title)" }
            [PSCustomObject]@{ Text = "Reviewer: $($first.Reviewer). Please answer by $($Campaign.Due)." }
            [PSCustomObject]@{ Text = 'For each person on the first sheet, choose Keep if they still need this access for their job, or Remove if they do not.' }
            [PSCustomObject]@{ Text = 'If you are not sure, ask the person before choosing Keep. Add a comment for anything flagged High that you keep.' }
            [PSCustomObject]@{ Text = 'Do not change the Item and Review columns. Save the file and send it back to whoever sent it to you.' }
        )
        Export-AuditWorkbook -Path (Join-Path $Folder "Send/$file.xlsx") -Sheets @(@{ Name = 'Decide'; Columns = $columns; Rows = $rows; Decide = 'Keep,Remove' }, @{ Name = 'How to answer'; Columns = @(@{ Key = 'Text'; Label = 'How to answer'; Width = 110 }); Rows = $help })
    }
}

function Assert-CampaignOpen {
    param($Campaign)
    if ($Campaign.Signed) { throw 'This review is signed off and cannot be changed. Start a new one.' }
}

function Import-CampaignAnswer {
    # Reads an answered workbook. Rows from another review, or for another reviewer, are refused.
    param([string]$Folder, [byte[]]$Bytes, [string]$Name)
    $file = Join-Path $Folder 'review.json'
    $campaign = Read-JsonFile $file
    Assert-CampaignOpen $campaign
    $rows = @(Read-ListRow -Bytes $Bytes -Name $Name)
    $head = @($rows[0] | ForEach-Object { ([string]$_).Trim() })
    $at = @{}
    foreach ($column in 'Decision', 'Comment', 'Item', 'Review') { $at[$column] = [array]::IndexOf($head, $column); if ($at[$column] -lt 0) { throw "This file has no $column column, so it is not one of the review files." } }
    $cell = { param($Row, [string]$Column) if ($at[$Column] -lt $Row.Count) { ([string]$Row[$at[$Column]]).Trim() } else { '' } }
    $byId = @{}
    foreach ($item in $campaign.Items) { $byId[[int]$item.Id] = $item }
    $answers = @(foreach ($row in @($rows | Select-Object -Skip 1)) {
            $number = 0
            # Excel may have dropped the zeros in front.
            if (-not [int]::TryParse((& $cell $row 'Item'), [ref]$number)) { continue }
            if ((& $cell $row 'Review') -ne $campaign.Code) { throw 'This file belongs to a different review.' }
            if (-not $byId.ContainsKey($number)) { throw "Item $number is not part of this review." }
            [PSCustomObject]@{ Item = $byId[$number]; Decision = & $cell $row 'Decision'; Comment = & $cell $row 'Comment' }
        })
    if (-not $answers.Count) { throw 'There are no answers in this file.' }
    $people = @($answers | ForEach-Object { "$($_.Item.Reviewer)|$($_.Item.Email)" } | Select-Object -Unique)
    if ($people.Count -gt 1) { throw 'This file mixes items from more than one reviewer. Import each reviewer''s own file.' }
    $reviewer = $answers[0].Item.Reviewer
    $now = Format-AuditDate ([DateTime]::UtcNow) -Time
    $taken = 0; $blank = 0; $odd = 0
    foreach ($answer in $answers) {
        if (-not $answer.Decision) { $blank++; continue }
        if ($answer.Decision -notin 'Keep', 'Remove') { $odd++; continue }
        # An item already proven gone keeps its answer.
        if ($answer.Item.Removed) { continue }
        $answer.Item.Decision = (Get-Culture).TextInfo.ToTitleCase($answer.Decision.ToLowerInvariant()); $answer.Item.Comment = $answer.Comment; $answer.Item.DecidedBy = $reviewer; $answer.Item.DecidedOn = $now
        $taken++
    }
    $null = [IO.Directory]::CreateDirectory((Join-Path $Folder 'Answers'))
    $kept = "$([DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss', [Globalization.CultureInfo]::InvariantCulture)) $(Get-SafeFileName $reviewer)$([IO.Path]::GetExtension($Name).ToLowerInvariant())"
    [IO.File]::WriteAllBytes((Join-Path $Folder "Answers/$kept"), $Bytes)
    $campaign.Files = @($campaign.Files) + [PSCustomObject]@{ Name = $kept; Hash = Get-FileSha256 (Join-Path $Folder "Answers/$kept"); Reviewer = $reviewer; By = Get-RunIdentity; On = $now }
    Write-JsonFile $file $campaign
    $null = Add-HistoryRecord -Folder (Split-Path $Folder -Parent) -Context @{ Domain = $campaign.Domain; Demo = $campaign.Demo } -Type 'Review' -Summary "Took in answers from $reviewer for $($campaign.Title)" -Result 'Done' -Detail @{ File = $kept; Answers = $taken }
    $message = "$taken answer$(if ($taken -ne 1) { 's' }) taken in from $reviewer."
    if ($blank) { $message += " $blank left blank." }
    if ($odd) { $message += " $odd had something other than Keep or Remove and were skipped." }
    $message
}

function Set-CampaignDecision {
    # Answers given in the tool are recorded under the name of the person using it, never the reviewer's.
    param([string]$Folder, [string[]]$Id, [string]$Decision, [string]$Comment)
    if ($Decision -notin 'Keep', 'Remove', '') { throw 'Choose Keep or Remove.' }
    $file = Join-Path $Folder 'review.json'
    $campaign = Read-JsonFile $file
    Assert-CampaignOpen $campaign
    $me = Get-RunIdentity
    $now = Format-AuditDate ([DateTime]::UtcNow) -Time
    foreach ($item in $campaign.Items) {
        if ($Id -notcontains $item.Id -or $item.Removed) { continue }
        $item.Decision = $Decision; $item.Comment = $Comment.Trim(); $item.DecidedBy = "$me, in the tool"; $item.DecidedOn = $now
        if (-not $Decision) { $item.DecidedBy = ''; $item.DecidedOn = '' }
    }
    Write-JsonFile $file $campaign
}

function Set-CampaignDue {
    # Gives reviewers more time. The old date stays in the history.
    param([string]$Folder, [string]$Due)
    if ((Get-DateAge $Due) -gt 0 -or $Due -notmatch '^\d{4}-\d{2}-\d{2}$') { throw 'Choose a due date that has not passed.' }
    $file = Join-Path $Folder 'review.json'
    $campaign = Read-JsonFile $file
    Assert-CampaignOpen $campaign
    $old = $campaign.Due
    $campaign.Due = $Due
    Write-JsonFile $file $campaign
    $null = Add-HistoryRecord -Folder (Split-Path $Folder -Parent) -Context @{ Domain = $campaign.Domain; Demo = $campaign.Demo } -Type 'Review' -Summary "Moved the due date of $($campaign.Title) from $old to $Due" -Result 'Done' -Detail @{ Folder = Split-Path $Folder -Leaf }
}

function Set-CampaignReviewer {
    # Hands items to someone else, and makes that person's file. Items with an answer keep the reviewer who gave it.
    param($Context, [string]$Folder, [string[]]$Id, [string]$ReviewerDN)
    $file = Join-Path $Folder 'review.json'
    $campaign = Read-JsonFile $file
    Assert-CampaignOpen $campaign
    $person = @(Get-DirectoryAccountSet -Context $Context -DN @($ReviewerDN))[0]
    if (-not $person -or $person.Class -ne 'user') { throw 'Choose a person to review these.' }
    if ($person.Control -band 2) { throw "$($person.Name) is disabled, so they cannot answer." }
    $name = $person.DisplayName
    if (-not $name) { $name = $person.Name }
    $moved = 0; $own = 0; $done = 0
    foreach ($item in $campaign.Items) {
        if ($Id -notcontains $item.Id) { continue }
        if ($item.Decision) { $done++; continue }
        if ($item.DN -eq $person.DN) { $own++; continue }
        $item.Note = "Handed over from $($item.Reviewer)"; $item.Reviewer = $name; $item.Email = $person.Email
        $moved++
    }
    if (-not $moved) { throw $(if ($own) { "$name cannot review their own access." } else { 'These already have an answer.' }) }
    # New files for everyone, so nobody's file still holds an item that is no longer theirs.
    Get-ChildItem -LiteralPath (Join-Path $Folder 'Send') -Filter '*.xlsx' | Remove-Item
    Export-CampaignSheet -Campaign $campaign -Folder $Folder
    Write-JsonFile $file $campaign
    $null = Add-HistoryRecord -Folder (Split-Path $Folder -Parent) -Context @{ Domain = $campaign.Domain; Demo = $campaign.Demo } -Type 'Review' -Summary "Handed $moved items of $($campaign.Title) to $name" -Result 'Done' -Detail @{ Folder = Split-Path $Folder -Leaf; Items = $moved }
    $message = "$moved item$(if ($moved -ne 1) { 's' }) handed to $name. New files are in the Send folder."
    if ($own) { $message += " $own left out, because nobody reviews their own access." }
    if ($done) { $message += " $done already had an answer." }
    $message
}

function Update-CampaignProof {
    # Looks in AD whether everything marked Remove is really gone.
    param($Context, [string]$Folder)
    $file = Join-Path $Folder 'review.json'
    $campaign = Read-JsonFile $file
    Assert-CampaignOpen $campaign
    $now = Format-AuditDate ([DateTime]::UtcNow) -Time
    foreach ($item in @($campaign.Items | Where-Object { $_.Decision -eq 'Remove' })) {
        try { $there = Test-DirectMember -Context $Context -GroupDN $item.GroupDN -MemberDN $item.DN; $item.Removed = $(if ($there) { '' } else { 'Yes' }); $item.CheckedOn = $now }
        catch { $item.Removed = ''; $item.CheckedOn = '' }
    }
    Write-JsonFile $file $campaign
}

function Complete-AccessCampaign {
    # Signs a review off and locks it. Anything unfinished has to be explained.
    param($Context, [string]$Folder, [string]$Note)
    Update-CampaignProof -Context $Context -Folder $Folder
    $file = Join-Path $Folder 'review.json'
    $campaign = Read-JsonFile $file
    $open = @($campaign.Items | Where-Object { -not $_.Decision }).Count
    $left = @($campaign.Items | Where-Object { $_.Decision -eq 'Remove' -and -not $_.Removed }).Count
    if (($open -or $left) -and -not $Note.Trim()) { throw "$open without an answer and $left still to remove. Finish them, or explain why you are signing off anyway." }
    $campaign.Signed = [PSCustomObject]@{ By = Get-RunIdentity; On = Format-AuditDate ([DateTime]::UtcNow) -Time; Note = $Note.Trim(); Unanswered = $open; NotRemoved = $left }
    $width = @{ Why = 50; Name = 26; Group = 28; Comment = 30; DN = 50; GroupDN = 50; Reviewer = 24; DecidedBy = 28 }
    $labels = [ordered]@{ Decision = 'Decision'; Name = 'Name'; Account = 'Account'; Kind = 'Type'; Group = 'Access to'; Level = 'Level'; Why = 'Why it was flagged'; Reviewer = 'Reviewer'; Note = 'Reviewer note'; DecidedBy = 'Answered by'; DecidedOn = 'Answered on'; Comment = 'Comment'; Removed = 'Proven removed'; CheckedOn = 'Checked on'; Id = 'Item'; DN = 'AD location'; GroupDN = 'Group location' }
    $facts = @(foreach ($pair in @(@('Review', $campaign.Title), @('Domain', $campaign.Domain), @('Started', "$($campaign.Started) by $($campaign.StartedBy)"), @('Due', $campaign.Due), @('Based on audit', $campaign.Audit), @('Signed off', "$($campaign.Signed.On) by $($campaign.Signed.By)"), @('Items', @($campaign.Items).Count), @('Kept', @($campaign.Items | Where-Object { $_.Decision -eq 'Keep' }).Count), @('Removed and checked', @($campaign.Items | Where-Object { $_.Removed }).Count), @('No answer', $open), @('Not removed', $left), @('Note', $campaign.Signed.Note))) { [PSCustomObject]@{ What = $pair[0]; Value = [string]$pair[1] } })
    $evidence = Join-Path $Folder 'evidence.xlsx'
    Export-AuditWorkbook -Path $evidence -Sheets @(
        @{ Name = 'Sign-off'; Rows = $facts; Columns = @(@{ Key = 'What'; Label = 'What'; Width = 24 }, @{ Key = 'Value'; Label = 'Value'; Width = 80 }) }
        @{ Name = 'Decisions'; Rows = @($campaign.Items); Columns = @($labels.Keys | ForEach-Object { @{ Key = $_; Label = $labels[$_]; Width = $(if ($width[$_]) { $width[$_] } else { 16 }) } }) }
        @{ Name = 'Files taken in'; Rows = @($campaign.Files); Columns = @(@{ Key = 'Reviewer'; Label = 'Reviewer'; Width = 26 }, @{ Key = 'Name'; Label = 'File'; Width = 44 }, @{ Key = 'On'; Label = 'Taken in'; Width = 24 }, @{ Key = 'By'; Label = 'By'; Width = 26 }, @{ Key = 'Hash'; Label = 'SHA-256'; Width = 68 }) }
    )
    Write-JsonFile $file $campaign
    # The hashes go into the history, where each line is tied to the one before it.
    $null = Add-HistoryRecord -Folder (Split-Path $Folder -Parent) -Context @{ Domain = $campaign.Domain; Demo = $campaign.Demo } -Type 'Review' -Summary "Signed off $($campaign.Title)" -Result 'Done' -Detail @{ Reason = $campaign.Signed.Note; Unanswered = $open; NotRemoved = $left; ReviewHash = Get-FileSha256 $file; EvidenceHash = Get-FileSha256 $evidence }
}

function Get-CampaignSummary {
    param([string]$Folder)
    $campaign = Read-JsonFile (Join-Path $Folder 'review.json')
    $items = @($campaign.Items)
    $answered = @($items | Where-Object { $_.Decision }).Count
    $toRemove = @($items | Where-Object { $_.Decision -eq 'Remove' -and -not $_.Removed }).Count
    $state = 'Open'
    if ($campaign.Signed) { $state = 'Signed off' } elseif ((Get-DateAge $campaign.Due) -gt 0) { $state = 'Overdue' } elseif ($answered -eq $items.Count -and -not $toRemove) { $state = 'Ready to sign' }
    @{
        title = $campaign.Title; domain = $campaign.Domain; demo = [bool]$campaign.Demo; due = $campaign.Due; started = $campaign.Started; by = $campaign.By; total = $items.Count; answered = $answered; toRemove = $toRemove
        removed = @($items | Where-Object { $_.Removed }).Count; state = $state; signed = $campaign.Signed; folder = Split-Path $Folder -Leaf
    }
}
