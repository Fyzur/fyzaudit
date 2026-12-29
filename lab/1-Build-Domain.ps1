<#
.SYNOPSIS
    Builds the lab domain on DC01 and plants the flaws. Run it, let it restart, then run it again.
.DESCRIPTION
    First run:  installs Active Directory, makes the corp.test domain and restarts.
    Second run: turns the clock back, creates accounts of different ages, moves time forward to today,
                then plants the flaws. AD does not let anyone write these dates by hand.
    ONLY for an empty lab machine. It makes the domain unsafe on purpose.
.PARAMETER Bulk
    Also adds this many users to one group, to test large groups. 1800 is a good number, because AD hands
    out member lists 1500 at a time.
#>
[CmdletBinding()]
param([ValidateRange(0, 20000)][int]$Bulk = 0)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Lab.Common.ps1')
$lab = & (Join-Path $PSScriptRoot 'LabData.ps1')
Assert-LabAdmin
$system = Get-CimInstance Win32_ComputerSystem
$state = Join-Path $LabHome 'state.json'

# 3 and below: not a domain controller yet.
if ($system.DomainRole -lt 4) {
    if ($system.PartOfDomain) { throw "This computer is already joined to $($system.Domain). Use a new, empty server for the lab." }
    if ($system.DomainRole -lt 2) { throw 'This is not Windows Server. The domain needs Windows Server.' }
    Confirm-Lab "This turns $env:COMPUTERNAME into the domain controller of a deliberately unsafe domain called $($lab.Domain)."
    $recovery = Read-Host 'Choose a recovery password for the domain (you will not need it in the lab)' -AsSecureString
    Write-Step 'Installing Active Directory (about 5 minutes)'
    $null = Install-WindowsFeature AD-Domain-Services, GPMC -IncludeManagementTools
    Write-Step "Making the domain $($lab.Domain)"
    Install-ADDSForest -DomainName $lab.Domain -DomainNetbiosName $lab.NetBios -InstallDns -SafeModeAdministratorPassword $recovery -Force -NoRebootOnCompletion | Out-Null
    Write-Host "`nThe computer restarts now. Wait 5 minutes, sign in again as $($lab.NetBios)\$env:USERNAME with the same password, and run this script again." -ForegroundColor Green
    Restart-Computer -Force
    return
}

Import-Module ActiveDirectory
$domain = Get-ADDomain -Server 127.0.0.1
if ($domain.DNSRoot -ne $lab.Domain) { throw "This is a domain controller of $($domain.DNSRoot), not of the lab. Nothing was changed." }
if (Test-Path -LiteralPath $state) { if ((Get-Content -LiteralPath $state -Raw | ConvertFrom-Json).Finished) { throw 'The lab is already built. Run 3-Check-Lab.ps1 to check it. To start over, delete the machine and make a new one.' } }
Confirm-Lab "This plants security flaws in $($lab.Domain) and changes this computer's clock for about 10 minutes. Do not close the window. If Remote Desktop drops, wait 15 minutes and sign in again."
if (Test-Path -LiteralPath $state) { Write-Host 'This carries on where it stopped. Use the same lab password as before.' -ForegroundColor Yellow }
$password = Read-LabPassword $lab
# In Azure a new server keeps asking Azure for names, and Azure does not know the lab domain.
Set-LabDns '127.0.0.1'
$base = $domain.DistinguishedName
$root = "OU=$($lab.Root),$base"
# An IP address makes Windows use NTLM. Kerberos tickets stop working when the clock moves.
$at = @{ Server = '127.0.0.1' }

function Add-LabUser($User) {
    if (Get-ADObject @at -LDAPFilter "(sAMAccountName=$($User.Sam))") { return }
    $new = @{ Name = $User.Name; SamAccountName = $User.Sam; UserPrincipalName = "$($User.Sam)@$($lab.Domain)"; DisplayName = $User.Name; AccountPassword = $password; Enabled = $true; Path = "OU=Staff,$root" }
    if ($User.Service) { $new.Path = "OU=Service Accounts,$root" }
    else {
        $family, $given = $User.Name -split ', '
        $new.GivenName = $given; $new.Surname = $family; $new.Title = $User.Title; $new.Department = $User.Dept; $new.Company = 'Example Corp'; $new.Office = 'Head office'
        $new.EmailAddress = "$($User.Sam)@$($lab.Domain)"; $new.EmployeeID = Get-LabEmployeeId $lab $User.Sam
    }
    if ($User.Description) { $new.Description = $User.Description }
    if ($User.Manager) { $new.Manager = (Get-ADUser @at -Identity $User.Manager).DistinguishedName }
    if ($User.NeverExpires) { $new.PasswordNeverExpires = $true }
    New-ADUser @at @new
}

function Invoke-SignIn($Sam) {
    # A real sign-in against the domain controller, which is what writes the last sign-in date.
    Add-Type -AssemblyName System.DirectoryServices.Protocols
    $link = New-Object DirectoryServices.Protocols.LdapConnection('127.0.0.1')
    try {
        $link.AuthType = 'Ntlm'
        $link.SessionOptions.Signing = $true
        $link.SessionOptions.Sealing = $true
        $link.Credential = New-Object Net.NetworkCredential($Sam, $password, $lab.NetBios)
        $link.Bind()
    }
    finally { $link.Dispose() }
}

# Everything that has to happen in the past, oldest first.
$plan = @(
    @{ Age = 900; Order = 0; Do = 'Start'; Text = 'The domain, its folders and its rules' }
    foreach ($user in $lab.Users) {
        @{ Age = $user.Created; Order = 1; Do = 'User'; Item = $user; Text = "Create $($user.Sam)" }
        if ($user.Password) { @{ Age = $user.Password; Order = 2; Do = 'Password'; Item = $user; Text = "Change the password of $($user.Sam)" } }
        if ($user.SignIn) { @{ Age = $user.SignIn; Order = 3; Do = 'SignIn'; Item = $user; Text = "$($user.Sam) signs in" } }
        if ($user.Disabled) { @{ Age = $user.Disabled; Order = 4; Do = 'Disable'; Item = $user; Text = "Disable $($user.Sam)" } }
    }
    foreach ($computer in $lab.Computers) { @{ Age = $computer.Created; Order = 1; Do = 'Computer'; Item = $computer; Text = "Create $($computer.Name)" } }
)
$position = 0
$plan = @($plan | ForEach-Object { $_.Index = $position; $position++; $_ } | Sort-Object @{ e = { - $_.Age } }, @{ e = { $_.Order } }, @{ e = { $_.Index } })

$null = New-Item -ItemType Directory -Path $LabHome -Force
$done = 0
if (Test-Path -LiteralPath $state) {
    $saved = Get-Content -LiteralPath $state -Raw | ConvertFrom-Json
    $done = [int]$saved.Done
    # If the computer stopped halfway, its clock can still be in the past. Everything below would then get wrong dates.
    if ([DateTime]::UtcNow.Ticks -lt [long]$saved.Real) {
        Start-TimeSync @(@{ Name = 'w32time' }, @{ Name = 'vmictimesync' })
        throw 'The clock of this computer is still in the past. Set it to the right date and time in Settings, then run this script again.'
    }
    Write-Step "Carrying on after step $done"
}
Start-Transcript -Path (Join-Path $LabHome 'build.log') -Append | Out-Null
if ($done -lt $plan.Count) {
    $services = @(Stop-TimeSync)
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $real = [DateTime]::UtcNow
    try {
        $age = -1
        for ($i = $done; $i -lt $plan.Count; $i++) {
            $step = $plan[$i]
            if ($step.Age -ne $age) {
                $age = $step.Age
                Write-Step "$age days ago"
                Set-LabClock ($real + $watch.Elapsed).AddDays(-$age)
            }
            Write-Host "  $($step.Text)"
            Invoke-LabStep {
                switch ($step.Do) {
                    'Start' {
                        Set-LabPasswordPolicy $lab
                        if (-not (Get-ADOrganizationalUnit @at -LDAPFilter "(ou=$($lab.Root))")) { New-ADOrganizationalUnit @at -Name $lab.Root -Path $base -ProtectedFromAccidentalDeletion $false }
                        foreach ($name in 'Staff', 'Service Accounts', 'Groups', 'Computers') { if (-not (Get-ADOrganizationalUnit @at -LDAPFilter "(ou=$name)" -SearchBase $root)) { New-ADOrganizationalUnit @at -Name $name -Path $root -ProtectedFromAccidentalDeletion $false } }
                        # Gives the key behind every sign-in ticket an old date.
                        Set-ADAccountPassword @at -Identity krbtgt -Reset -NewPassword (New-RandomPassword)
                    }
                    'User' { Add-LabUser $step.Item }
                    'Computer' { if (-not (Get-ADObject @at -LDAPFilter "(sAMAccountName=$($step.Item.Name)$)")) { New-ADComputer @at -Name $step.Item.Name -SamAccountName "$($step.Item.Name)$" -Path "OU=Computers,$root" -Enabled $true } }
                    'Password' { Set-ADAccountPassword @at -Identity $step.Item.Sam -Reset -NewPassword $password }
                    'SignIn' { Invoke-SignIn $step.Item.Sam }
                    'Disable' { Disable-ADAccount @at -Identity $step.Item.Sam }
                }
            }
            Save-LabState $state @{ Done = $i + 1; Finished = $false; Real = [string]($real + $watch.Elapsed).Ticks }
        }
    }
    finally {
        # Even if setting the clock fails here, Windows gets its time service back and corrects it.
        try { Set-LabClock ($real + $watch.Elapsed) } finally { Start-TimeSync $services }
        # Tickets and connections from the past do not work any more.
        $null = & klist.exe purge
        $null = & klist.exe -li 0x3e7 purge
        Restart-Service -Name ADWS -Force
        Write-Step "The clock is back to $(Get-Date)"
    }
}

Write-Step 'Creating groups'
$groups = "OU=Groups,$root"
foreach ($group in $lab.Groups) {
    if (Get-ADGroup @at -LDAPFilter "(sAMAccountName=$(ConvertTo-LabFilter $group.Name))") { continue }
    $new = @{ Name = $group.Name; SamAccountName = $group.Name; GroupCategory = 'Security'; GroupScope = 'DomainLocal'; Path = $groups }
    # Only universal groups can be nested in each other and take members from another domain. Well-known SIDs need domain local.
    if (@($group.Members | Where-Object { $_ -like 'S-1-*' }).Count -eq 0 -and $group.Name -ne 'Payroll-Files-RW') { $new.GroupScope = 'Universal' }
    if ($group.Description) { $new.Description = $group.Description }
    if ($group.Owner) { $new.ManagedBy = (Get-ADUser @at -Identity $group.Owner).DistinguishedName }
    New-ADGroup @at @new
}
Write-Step 'Creating the managed service account'
if (-not (Get-ADObject @at -LDAPFilter "(sAMAccountName=$($lab.Gmsa)$)")) {
    # Dating the key 10 hours back skips the usual wait. Fine with one domain controller, never in production.
    if (-not @(Get-KdsRootKey).Count) { $null = Add-KdsRootKey -EffectiveTime (Get-Date).AddHours(-10) }
    # The new key can take a moment to appear.
    Invoke-LabStep { New-ADServiceAccount @at -Name $lab.Gmsa -DNSHostName "$($lab.Gmsa).$($lab.Domain)" -PrincipalsAllowedToRetrieveManagedPassword 'Domain Controllers' -Path "OU=Service Accounts,$root" }
}
Write-Step 'Filling groups'
foreach ($group in $lab.Groups) { foreach ($member in $group.Members) { Add-LabMember $group.Name $member } }
foreach ($name in $lab.Admins.Keys) { foreach ($member in $lab.Admins[$name]) { Add-LabMember $name $member } }

Write-Step 'Planting risky account settings'
foreach ($user in $lab.Users) {
    $id = @{ Identity = $user.Sam }
    if ($user.Spn) { Set-ADUser @at @id -ServicePrincipalNames @{ Replace = @($user.Spn) } }
    if ($user.Expired) { Set-ADAccountExpiration @at @id -DateTime (Get-Date).AddDays(-$user.Expired) }
    if ($user.NoPreauth) { Set-ADAccountControl @at @id -DoesNotRequirePreAuth $true }
    if ($user.Reversible) { Set-ADAccountControl @at @id -AllowReversiblePasswordEncryption $true }
    if ($user.NoPassword) { Set-ADAccountControl @at @id -PasswordNotRequired $true }
    if ($user.Encryption) { Set-ADUser @at @id -Replace @{ 'msDS-SupportedEncryptionTypes' = [int]$user.Encryption } }
    if ($user.Delegation -eq 'Any') { Set-ADAccountControl @at @id -TrustedForDelegation $true }
    elseif ($user.Delegation) { Set-ADUser @at @id -Replace @{ 'msDS-AllowedToDelegateTo' = @($user.Delegation) }; Set-ADAccountControl @at @id -TrustedToAuthForDelegation $true }
}

Write-Step 'Giving out rights quietly'
foreach ($item in $lab.Rights) {
    $place = $base
    if ($item.Where -ne 'Root') { $place = "OU=$($item.Where),$root" }
    Add-LabRight -On $place -Sid (Get-LabSid $item.Who) -Right $item.Right
}
Add-LabRight -On (Get-ADGroup @at -Identity $lab.OneGroup.Group).DistinguishedName -Sid (Get-LabSid $lab.OneGroup.Who) -Right 'EditThisGroup'
Add-LabRight -On (Get-ADUser @at -Identity $lab.Hidden.Who).DistinguishedName -Sid (Get-LabSid $lab.Hidden.From) -Right 'Hide'

Write-Step 'Leaving an old password file in group policy'
$policy = Get-LabPolicyFolder $lab
$null = New-Item -ItemType Directory -Path $policy -Force
[IO.File]::WriteAllText("$policy\Groups.xml", '<?xml version="1.0" encoding="utf-8"?><Groups><User name="LocalAdmin"><Properties action="U" userName="LocalAdmin" cpassword="THIS-IS-NOT-A-REAL-PASSWORD"/></User></Groups>')
if (-not (Get-ADFineGrainedPasswordPolicy @at -Filter "Name -eq 'Admins'")) { New-ADFineGrainedPasswordPolicy @at -Name 'Admins' -Precedence 10 -MinPasswordLength 16 -ComplexityEnabled $true -LockoutThreshold 5 -LockoutDuration '00:30:00' -LockoutObservationWindow '00:30:00' -MaxPasswordAge '365.00:00:00' -MinPasswordAge '00:00:00' -PasswordHistoryCount 24 -ReversibleEncryptionEnabled $false }

if ($Bulk) {
    Write-Step "Adding $Bulk extra users (this can take 10 minutes)"
    if (-not (Get-ADOrganizationalUnit @at -LDAPFilter '(ou=Bulk)' -SearchBase $root)) { New-ADOrganizationalUnit @at -Name 'Bulk' -Path $root -ProtectedFromAccidentalDeletion $false }
    if (-not (Get-ADGroup @at -LDAPFilter '(sAMAccountName=Bulk-Everyone)')) { New-ADGroup @at -Name 'Bulk-Everyone' -SamAccountName 'Bulk-Everyone' -GroupScope Universal -Path $groups -Description "Large group with $Bulk members" -ManagedBy (Get-ADUser @at -Identity kito).DistinguishedName }
    $names = @(1..$Bulk | ForEach-Object { 'bulk{0:00000}' -f $_ })
    foreach ($name in $names) { if (-not (Get-ADObject @at -LDAPFilter "(sAMAccountName=$name)")) { New-ADUser @at -Name $name -SamAccountName $name -Path "OU=Bulk,$root" -AccountPassword $password -Enabled $true } }
    # Only those who are not in it yet, so this can run again.
    $large = (Get-ADGroup @at -Identity 'Bulk-Everyone').DistinguishedName
    $left = @(Get-ADObject @at -SearchBase "OU=Bulk,$root" -LDAPFilter "(&(objectClass=user)(!(memberOf=$large)))" | ForEach-Object { $_.DistinguishedName })
    for ($start = 0; $start -lt $left.Count; $start += 500) { Set-ADObject @at -Identity $large -Add @{ member = @($left[$start..([Math]::Min($start + 499, $left.Count - 1))]) } }
}

Write-Step 'Writing the test files'
Export-LabFile $lab $LabHome
if (-not (Get-SmbShare -Name 'LabFiles' -ErrorAction SilentlyContinue)) { $null = New-SmbShare -Name 'LabFiles' -Path (Join-Path $LabHome 'files') -ReadAccess 'Authenticated Users' }
Save-LabState $state @{ Done = $plan.Count; Finished = $true }
Stop-Transcript | Out-Null
Write-Host "`nThe lab is built. Restart this computer once, then run .\3-Check-Lab.ps1 to make sure every flaw is in place." -ForegroundColor Green
