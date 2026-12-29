# Shared by the lab scripts.
$LabHome = 'C:\FyzLab'

function Write-Step([string]$Text) { Write-Host "`n$Text" -ForegroundColor Cyan }

function Assert-LabAdmin {
    $me = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Right-click PowerShell and choose Run as administrator, then try again.' }
}

function Confirm-Lab([string]$Text) {
    Write-Host "`n$Text" -ForegroundColor Yellow
    Write-Host 'Use this only on an empty lab machine that nothing else depends on.' -ForegroundColor Yellow
    if ((Read-Host 'Type LAB to go on') -cne 'LAB') { throw 'Stopped. Nothing was changed.' }
}

function Read-LabPassword($Lab) {
    # One password for every lab account. It is asked for, never written in a file.
    $first = Read-Host 'Choose one password for all lab accounts (12 or more characters, mixed)' -AsSecureString
    $second = Read-Host 'Again' -AsSecureString
    $text = (New-Object Net.NetworkCredential('', $first)).Password
    if ($text -cne (New-Object Net.NetworkCredential('', $second)).Password) { throw 'The passwords do not match.' }
    if ($text.Length -lt 12 -or $text -cnotmatch '[a-z]' -or $text -cnotmatch '[A-Z]' -or $text -notmatch '\d') { throw 'Use 12 or more characters with upper case, lower case and a number.' }
    # Windows refuses a password that holds part of the person's own name, which would stop the build halfway.
    $parts = @($Lab.Users | ForEach-Object { $_.Sam; $_.Name -split '[ ,.\-_#]+' }) + 'Jonas', 'Keller', 'jkeller', 'Sofia', 'Rossi', 'srossi', 'Marc', 'Dubois', 'mdubois', 'emeasql', 'bulk0'
    foreach ($part in @($parts | Where-Object { $_.Length -ge 3 } | Select-Object -Unique)) {
        if ($text.IndexOf($part, [StringComparison]::OrdinalIgnoreCase) -ge 0) { throw "The password contains '$part', which is part of a lab account's name. Windows would refuse it. Choose another one." }
    }
    $first
}

function New-RandomPassword {
    $bytes = New-Object byte[] 24
    $random = [Security.Cryptography.RandomNumberGenerator]::Create()
    $random.GetBytes($bytes)
    $random.Dispose()
    ConvertTo-SecureString ('aA1!' + [Convert]::ToBase64String($bytes)) -AsPlainText -Force
}

function Save-LabState([string]$Path, $Value) { [IO.File]::WriteAllText($Path, (ConvertTo-Json $Value)) }

function ConvertTo-LabFilter([string]$Text) { $Text.Replace('\', '\5c').Replace('*', '\2a').Replace('(', '\28').Replace(')', '\29') }

function Get-LabEmployeeId($Lab, [string]$Sam) {
    # Numbers follow the order of the list, so every file agrees on them.
    $number = [array]::IndexOf(@($Lab.Users | ForEach-Object { $_.Sam }), $Sam)
    if ($number -lt 0) { throw "There is no lab user called $Sam." }
    [string](41001 + $number)
}

# --- The clock

function Stop-TimeSync {
    # Windows and the virtual machine host both correct the clock, so both are paused.
    foreach ($name in 'w32time', 'vmictimesync') {
        $service = Get-Service -Name $name -ErrorAction SilentlyContinue
        if (-not $service) { continue }
        @{ Name = $name }
        Set-Service -Name $name -StartupType Disabled
        Stop-Service -Name $name -Force -ErrorAction SilentlyContinue
    }
}

function Start-TimeSync($Services) {
    foreach ($item in $Services) {
        # w32time always starts by itself on a domain controller. The other one is started by Windows when needed.
        $type = 'Manual'
        if ($item.Name -eq 'w32time') { $type = 'Automatic' }
        Set-Service -Name $item.Name -StartupType $type
        Start-Service -Name $item.Name -ErrorAction SilentlyContinue
    }
    $null = & w32tm.exe /resync /force
}

function Set-LabClock([DateTime]$Utc) {
    # Twice, because the first change can move the computer between summer and winter time.
    $null = Set-Date -Date $Utc.ToLocalTime()
    $null = Set-Date -Date $Utc.ToLocalTime()
    $off = [Math]::Abs(([DateTime]::UtcNow - $Utc).TotalMinutes)
    if ($off -gt 90) { throw 'The clock did not change. Something is still correcting it.' }
}

function Invoke-LabStep([scriptblock]$Code) {
    # A clock jump can drop the connection to AD, so try again before giving up.
    foreach ($try in 1..4) {
        try { & $Code; return }
        catch {
            if ($try -eq 4) { throw }
            Write-Host "    Trying again: $($_.Exception.Message)" -ForegroundColor DarkYellow
            Restart-Service -Name ADWS -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds (5 * $try)
        }
    }
}

# --- AD helpers

function Set-LabDns([string[]]$Address) {
    $adapter = @(Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway })[0]
    if (-not $adapter) { throw 'No network connection with a gateway was found.' }
    Set-DnsClientServerAddress -InterfaceIndex $adapter.InterfaceIndex -ServerAddresses $Address
    Clear-DnsClientCache
}

function Get-LabSid([string]$Sam) {
    $found = Get-ADObject -Server 127.0.0.1 -LDAPFilter "(sAMAccountName=$(ConvertTo-LabFilter $Sam))" -Properties objectSid
    if (-not $found) { throw "$Sam was not found." }
    [Security.Principal.SecurityIdentifier]$found.objectSid
}

function Add-LabMember([string]$Group, [string]$Member) {
    $current = Get-ADGroup -Server 127.0.0.1 -Identity $Group -Properties member
    $target = $current.DistinguishedName
    if ($Member -like 'S-1-*') {
        if (@($current.member | Where-Object { $_ -like "CN=$Member,*" }).Count) { return }
        # Well-known identities have no account to point to, so AD makes a placeholder for them.
        $entry = New-Object DirectoryServices.DirectoryEntry("LDAP://127.0.0.1/$target")
        $null = $entry.psbase.Properties['member'].Add("<SID=$Member>")
        $entry.psbase.CommitChanges()
        $entry.psbase.Dispose()
        return
    }
    $filter = ConvertTo-LabFilter $Member
    $found = @(Get-ADObject -Server 127.0.0.1 -LDAPFilter "(|(sAMAccountName=$filter)(sAMAccountName=$filter$))")
    if ($found.Count -ne 1) { throw "$Member was found $($found.Count) times." }
    $value = $found[0].DistinguishedName
    if ($current.member -contains $value) { return }
    try { Set-ADObject -Server 127.0.0.1 -Identity $target -Add @{ member = $value } }
    catch { throw "Could not add $Member to ${Group}: $($_.Exception.Message)" }
}

function Get-LabPolicyFolder($Lab) {
    # The folder on this disk. Windows does not trust the shared path when it is opened by IP address.
    Join-Path $env:SystemRoot "SYSVOL\sysvol\$($Lab.Domain)\Policies\{11111111-2222-3333-4444-555555555555}\Machine\Preferences\Groups"
}

function Set-LabPasswordPolicy($Lab) {
    # The domain takes these settings from a policy file and applies it again after 16 hours. The clock jumps set that
    # off, so the file has to say the same, or the old values come back and every old password expires.
    $file = Join-Path $env:SystemRoot "SYSVOL\sysvol\$($Lab.Domain)\Policies\{31B2F340-016D-11D2-945F-00C04FB984F9}\MACHINE\Microsoft\Windows NT\SecEdit\GptTmpl.inf"
    $text = [IO.File]::ReadAllText($file)
    $wanted = [ordered]@{ MinimumPasswordAge = 0; MaximumPasswordAge = -1; MinimumPasswordLength = 8; PasswordHistorySize = 3; LockoutBadCount = 0 }
    foreach ($name in $wanted.Keys) {
        $line = "(?m)^$name\s*=[^\r\n]*"
        if ($text -notmatch $line) { throw "The domain's password policy file has no $name." }
        $text = $text -replace $line, "$name = $($wanted[$name])"
    }
    [IO.File]::WriteAllText($file, $text, [Text.Encoding]::Unicode)
    Set-ADDefaultDomainPasswordPolicy -Server 127.0.0.1 -Identity $Lab.Domain -MinPasswordLength 8 -ComplexityEnabled $true -MaxPasswordAge '00:00:00' -MinPasswordAge '00:00:00' -PasswordHistoryCount 3 -LockoutThreshold 0
}

function Add-LabRight([string]$On, [Security.Principal.SecurityIdentifier]$Sid, [string]$Right) {
    $user = [Guid]'bf967aba-0de6-11d0-a285-00aa003049e2'
    $group = [Guid]'bf967a9c-0de6-11d0-a285-00aa003049e2'
    $member = [Guid]'bf9679c0-0de6-11d0-a285-00aa003049e2'
    $rule = { param($Rights, $Kind, $Object, $Reach, $Class) New-Object DirectoryServices.ActiveDirectoryAccessRule($Sid, [DirectoryServices.ActiveDirectoryRights]$Rights, [Security.AccessControl.AccessControlType]$Kind, [Guid]$Object, [DirectoryServices.ActiveDirectorySecurityInheritance]$Reach, [Guid]$Class) }
    $rules = @(switch ($Right) {
            'ResetPassword' { & $rule 'ExtendedRight' 'Allow' '00299570-246d-11d0-a768-00aa006e0529' 'Descendents' $user }
            'EditMembers' { & $rule 'WriteProperty' 'Allow' $member 'Descendents' $group }
            'EditThisGroup' { & $rule 'WriteProperty' 'Allow' $member 'None' ([Guid]::Empty) }
            'Hide' { & $rule 'ReadProperty, ListObject' 'Deny' ([Guid]::Empty) 'None' ([Guid]::Empty) }
            'Replicate' {
                # The pair of rights that lets an account copy every password, known as DCSync.
                & $rule 'ExtendedRight' 'Allow' '1131f6aa-9c07-11d1-f79f-00c04fc2dcd2' 'None' ([Guid]::Empty)
                & $rule 'ExtendedRight' 'Allow' '1131f6ad-9c07-11d1-f79f-00c04fc2dcd2' 'None' ([Guid]::Empty)
            }
            default { throw "Unknown right $Right." }
        })
    $entry = New-Object DirectoryServices.DirectoryEntry("LDAP://127.0.0.1/$($On.Replace('/', '\/'))")
    # psbase reaches the object itself. Without it PowerShell looks for AD attributes with these names.
    $entry.psbase.Options.SecurityMasks = [DirectoryServices.SecurityMasks]::Dacl
    foreach ($item in $rules) { $entry.psbase.ObjectSecurity.AddAccessRule($item) }
    $entry.psbase.CommitChanges()
    $entry.psbase.Dispose()
}

function Export-LabFile($Lab, [string]$Folder) {
    # The lists you load into the tool while testing.
    $files = Join-Path $Folder 'files'
    $null = New-Item -ItemType Directory -Path $files -Force
    $utf8 = New-Object Text.UTF8Encoding($true)
    $culture = [Globalization.CultureInfo]::InvariantCulture
    $today = [DateTime]::UtcNow.Date
    $rows = @(foreach ($leaver in $Lab.Leavers) {
            $id = $leaver.Id; $name = $leaver.Name
            if ($leaver.Sam) { $id = Get-LabEmployeeId $Lab $leaver.Sam; $name = @($Lab.Users | Where-Object { $_.Sam -eq $leaver.Sam })[0].Name }
            [PSCustomObject]@{ Id = $id; Name = $name; Left = $today.AddDays(-$leaver.Left) }
        })
    $write = { param($File, $Lines) [IO.File]::WriteAllText((Join-Path $files $File), (@($Lines) -join "`r`n") + "`r`n", $utf8) }
    & $write 'leavers.csv' (@('Employee ID,Name,Termination date') + @($rows | ForEach-Object { "$($_.Id),`"$($_.Name)`",$($_.Left.ToString('yyyy-MM-dd', $culture))" }))
    # Both numbers are 12 or less, so nobody can tell the month from the day.
    & $write 'leavers-unclear-dates.csv' 'Employee ID,Name,Termination date', "$($rows[2].Id),`"$($rows[2].Name)`",03/04/2026"
    & $write 'leavers-no-id.csv' 'Full name,City', '"Smith, Jordan",Springfield'
    & $write 'groups.txt' (@('# One group on each line') + $Lab.AuditGroups + 'No-Such-Group')
    & $write 'users.txt' 'pwalsh', 'agarcia', 'mreyes', 'nobody.here'
}
