<#
.SYNOPSIS
    Checks that every planted flaw is really in the domain, using plain AD commands and not FyzAudit.
.DESCRIPTION
    Run it on DC01. If something here says Missing, the lab is wrong, and FyzAudit is not to blame.
#>
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Lab.Common.ps1')
$lab = & (Join-Path $PSScriptRoot 'LabData.ps1')
Import-Module ActiveDirectory
$at = @{ Server = '127.0.0.1' }
$results = New-Object System.Collections.Generic.List[object]
function Add-Check([string]$What, [scriptblock]$Test) {
    $ok = $false; $note = ''
    try { $ok = [bool](& $Test) } catch { $note = $_.Exception.Message }
    $results.Add([PSCustomObject]@{ Result = $(if ($ok) { 'In place' } else { 'Missing' }); What = $What; Note = $note })
}
# Ages count from the day the lab was built.
$now = [DateTime]::UtcNow
$built = Join-Path $LabHome 'state.json'
if (Test-Path -LiteralPath $built) { $now = (Get-Item -LiteralPath $built).LastWriteTimeUtc }
$age = { param($FileTime) if ($FileTime) { ($now - [DateTime]::FromFileTimeUtc([long]$FileTime)).TotalDays } else { -1 } }
$near = { param($Actual, $Wanted) [Math]::Abs($Actual - $Wanted) -le 3 }

Add-Check 'The clock is back to today' { [Math]::Abs(([DateTime]::UtcNow - $now).TotalDays) -lt 200 -and (Get-Service w32time).Status -eq 'Running' }
foreach ($user in $lab.Users) {
    $found = Get-ADUser @at -Identity $user.Sam -Properties *
    $sam = $user.Sam
    Add-Check "$sam was created $($user.Created) days ago" { & $near ($now - $found.whenCreated.ToUniversalTime()).TotalDays $user.Created }
    if ($user.SignIn) { Add-Check "$sam last signed in $($user.SignIn) days ago" { & $near (& $age $found.lastLogonTimestamp) $user.SignIn } }
    elseif (-not $user.SignIn) { Add-Check "$sam never signed in" { -not $found.lastLogonTimestamp } }
    if ($user.Password) { Add-Check "$sam has a password from $($user.Password) days ago" { & $near (& $age $found.pwdLastSet) $user.Password } }
    if ($user.Disabled) { Add-Check "$sam is disabled" { -not $found.Enabled } }
    if ($user.Expired) { Add-Check "$sam has expired" { $found.AccountExpirationDate -lt (Get-Date) } }
    if ($user.Spn) { Add-Check "$sam runs $($user.Spn)" { $found.servicePrincipalName -contains $user.Spn } }
    if ($user.NeverExpires) { Add-Check "$sam has a password that never expires" { $found.PasswordNeverExpires } }
    if ($user.NoPreauth) { Add-Check "$sam does not need pre-authentication" { $found.DoesNotRequirePreAuth } }
    if ($user.Reversible) { Add-Check "$sam stores its password in readable form" { $found.AllowReversiblePasswordEncryption } }
    if ($user.NoPassword) { Add-Check "$sam may have no password" { $found.PasswordNotRequired } }
    if ($user.Encryption) { Add-Check "$sam allows only old encryption" { $found.'msDS-SupportedEncryptionTypes' -eq $user.Encryption } }
    if ($user.Delegation -eq 'Any') { Add-Check "$sam can act as anyone" { $found.TrustedForDelegation } }
    elseif ($user.Delegation) { Add-Check "$sam can sign in as others to one service" { $found.TrustedToAuthForDelegation -and $found.'msDS-AllowedToDelegateTo' } }
}
foreach ($group in $lab.Groups) { Add-Check "$($group.Name) has $(@($group.Members).Count) direct members" { @((Get-ADGroup @at -Identity $group.Name -Properties member).member).Count -ge @($group.Members).Count } }
foreach ($name in $lab.Admins.Keys) { foreach ($member in $lab.Admins[$name]) { Add-Check "$member is in $name" { (Get-ADUser @at -Identity $member -Properties memberOf).memberOf -match "^CN=$name," } } }
Add-Check 'The managed service account exists' { Get-ADServiceAccount @at -Identity $lab.Gmsa }
$base = (Get-ADDomain @at).DistinguishedName
foreach ($item in $lab.Rights) {
    $place = $base
    if ($item.Where -ne 'Root') { $place = "OU=$($item.Where),OU=$($lab.Root),$base" }
    Add-Check "$($item.Who) can $($item.Right) on $($item.Where)" {
        $sid = (Get-LabSid $item.Who).Value
        (Get-ADObject @at -Identity $place -Properties nTSecurityDescriptor).nTSecurityDescriptor.GetAccessRules($true, $false, [Security.Principal.SecurityIdentifier]) | Where-Object { $_.IdentityReference.Value -eq $sid }
    }
}
Add-Check 'krbtgt has an old password' { (& $age (Get-ADUser @at -Identity krbtgt -Properties pwdLastSet).pwdLastSet) -gt 365 }
Add-Check 'Accounts never lock' { (Get-ADDefaultDomainPasswordPolicy @at).LockoutThreshold -eq 0 }
Add-Check 'The weak password policy stayed in place' { $policy = Get-ADDefaultDomainPasswordPolicy @at; $policy.PasswordHistoryCount -eq 3 -and $policy.MinPasswordLength -eq 8 -and $policy.MaxPasswordAge.TotalDays -eq 0 }
Add-Check 'A password file is left in group policy' { Test-Path (Join-Path (Get-LabPolicyFolder $lab) 'Groups.xml') }
Add-Check 'The test files are shared' { Test-Path (Join-Path $LabHome 'files\leavers.csv') }

$missing = @($results | Where-Object { $_.Result -eq 'Missing' })
foreach ($item in $missing) { Write-Host "Missing   $($item.What)  $($item.Note)" -ForegroundColor Red }
$file = Join-Path $LabHome 'lab-check.csv'
$results | Export-Csv -LiteralPath $file -NoTypeInformation -Encoding UTF8
Write-Host "`n$($results.Count - $missing.Count) of $($results.Count) flaws and settings are in place. Full list: $file" -ForegroundColor $(if ($missing.Count) { 'Yellow' } else { 'Green' })
