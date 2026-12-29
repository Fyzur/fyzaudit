<#
.SYNOPSIS
    Runs all ten audits on the lab and compares the results with the answer key.
.DESCRIPTION
    Run it on WS01. It only reads AD. Run it once as CORP\labadmin and once as CORP\auditor, because the
    two should see almost the same, and the differences are worth knowing.
.EXAMPLE
    .\4-Check-FyzAudit.ps1 -ToolPath C:\FyzAudit
#>
[CmdletBinding()]
param([string]$ToolPath = 'C:\FyzAudit', [string]$OutputPath = 'C:\Audits\Auto check', [Parameter(DontShow)]$Practice)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Lab.Common.ps1')
$lab = & (Join-Path $PSScriptRoot 'LabData.ps1')
$module = Join-Path $ToolPath 'src/FyzAudit.psd1'
if (-not (Test-Path -LiteralPath $module)) { throw "FyzAudit was not found in $ToolPath. Add -ToolPath with the folder that holds FyzAudit.ps1." }
Import-Module $module -Force
if ($Practice) { $null = Connect-AuditDirectory -Demo -Server $lab.Domain -DemoState $Practice }
else {
    $found = Connect-AuditDirectory -Server $lab.Domain
    if ($found.Domain -ne $lab.Domain) { throw "Connected to $($found.Domain), not to the lab. Nothing was checked." }
}
$me = [Environment]::UserName
$leavers = @(foreach ($item in $lab.Leavers) {
        $id = $item.Id
        if ($item.Sam) { $id = Get-LabEmployeeId $lab $item.Sam }
        [PSCustomObject]@{ Id = $id; Name = $item.Name; Left = [DateTime]::UtcNow.Date.AddDays(-$item.Left) }
    })
$audits = [ordered]@{
    Service = @{}; Leaver = @{ Leaver = $leavers }; Inactive = @{ Include = 'Both' }; Disabled = @{}; Group = @{ Group = $lab.AuditGroups }; User = @{ User = @('pwalsh') }
    Admin = @{}; Privilege = @{ Pair = @($lab.Pair) }; GroupHealth = @{}; Domain = @{}
}
$results = New-Object System.Collections.Generic.List[object]
function Add-Result([string]$Audit, [string]$What, [bool]$Ok, [string]$Note) { $results.Add([PSCustomObject]@{ Result = $(if ($Ok) { 'Pass' } else { 'FAIL' }); Audit = $Audit; Test = $What; Note = $Note }) }

foreach ($type in $audits.Keys) {
    Write-Host "Running $type" -ForegroundColor Cyan
    $options = $audits[$type]
    try { $package = New-AuditPackage -Type $type -OutputPath $OutputPath -Framework ISO27001 @options }
    catch { Add-Result $type 'The audit runs' $false $_.Exception.Message; continue }
    Add-Result $type 'The audit runs' $true "$($package.Accounts) results, data $($package.Result.ToLowerInvariant())"
    $changed = @(Test-AuditPackage -Path $package.Folder -ManifestHash $package.ManifestHash | Where-Object { $_.Result -ne 'Unchanged' })
    Add-Result $type 'Its files match their hashes' (-not $changed.Count) (@($changed | ForEach-Object { "$($_.File) $($_.Result)" }) -join ', ')
    $rows = @(Import-Csv -LiteralPath (Join-Path $package.Folder 'results.csv') -Encoding UTF8)
    foreach ($item in @($lab.Expect | Where-Object { $_.Audit -eq $type })) {
        if ($item.As -and $item.As -ne $me) { continue }
        $who = $item.Who
        # The CSV puts a mark in front of names that could run as a formula.
        $mine = @($rows | Where-Object { $_.Account -eq $who -or $_.Account -eq "$who$" -or $_.Name.TrimStart("'") -eq $who })
        if ($item.Absent) { Add-Result $type "$who is left out" (-not $mine.Count) ''; continue }
        if (-not $mine.Count) { Add-Result $type "$who is listed" $false 'Not in the results'; continue }
        $codes = @($mine | ForEach-Object { $_.FlagCodes -split '; ' } | Where-Object { $_ } | Select-Object -Unique)
        foreach ($code in $item.Find) { Add-Result $type "$who has $code" ($codes -contains $code) "Found: $($codes -join ', ')" }
        foreach ($code in $item.Not) { Add-Result $type "$who does not have $code" ($codes -notcontains $code) "Found: $($codes -join ', ')" }
        if ($item.Clean) {
            $bad = @($mine | Where-Object { $_.Level -in 'High', 'Review' })
            Add-Result $type "$who is not flagged" (-not $bad.Count) "Found: $($codes -join ', ')"
        }
        elseif (-not @($item.Find).Count) { Add-Result $type "$who is listed" $true '' }
    }
}
$history = Get-AuditHistory -Path $OutputPath
Add-Result 'History' 'Every audit was recorded' ($history.Records.Count -ge @($results | Where-Object { $_.Test -eq 'The audit runs' -and $_.Result -eq 'Pass' }).Count) "$($history.Records.Count) records"
Add-Result 'History' 'The history has no gaps or edits' $history.Intact ''

$failed = @($results | Where-Object { $_.Result -eq 'FAIL' })
Write-Host ''
foreach ($item in $failed) { Write-Host "FAIL  $($item.Audit): $($item.Test). $($item.Note)" -ForegroundColor Red }
$file = Join-Path $OutputPath "auto-check-$me.csv"
$results | Export-Csv -LiteralPath $file -NoTypeInformation -Encoding UTF8
Write-Host "$($results.Count - $failed.Count) of $($results.Count) checks passed as $me. Full list: $file" -ForegroundColor $(if ($failed.Count) { 'Yellow' } else { 'Green' })
if ($Practice) { $results }
