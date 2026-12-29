function Connect-AuditDirectory {
    <#
    .SYNOPSIS
        Connects to one or more domains. Other commands do this on their own if you skip it.
    .PARAMETER Server
        One or more domains or domain controllers. Leave it out to use the domain you are signed in to.
    .PARAMETER Demo
        Use a small made-up company instead of a real domain.
    #>
    [CmdletBinding()]
    param([string[]]$Server, [switch]$Demo, [Parameter(DontShow)]$DemoState)

    $shared = New-SharedState
    if ($Demo) {
        $shared.DemoState = $DemoState
        if (-not $DemoState) { $shared.DemoState = New-DemoForest }
    }
    else {
        if (-not (Get-Module -ListAvailable -Name ActiveDirectory)) {
            throw @'
The ActiveDirectory module is not installed. In PowerShell as administrator:
  Windows 10/11:  Add-WindowsCapability -Online -Name Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0
  Windows Server: Install-WindowsFeature RSAT-AD-PowerShell
Or try the tool without a domain: choose Demo company, or run .\FyzAudit.ps1 -Demo
'@
        }
        Import-Module ActiveDirectory -ErrorAction Stop
    }
    $wanted = @($Server | Where-Object { $_ -and $_.Trim() } | ForEach-Object { $_.Trim() } | Select-Object -Unique)
    if (-not $wanted.Count) { $wanted = @('') }
    $status = @(foreach ($name in $wanted) {
            try {
                $context = New-DomainContext -Shared $shared -Server $name -Demo ([bool]$Demo)
                if (@($shared.Contexts | ForEach-Object { $_.Domain }) -notcontains $context.Domain) { $shared.Contexts.Add($context) }
                [PSCustomObject]@{ Name = $name; Domain = $context.Domain; Server = $context.Server; Ok = $true; Message = '' }
            }
            catch {
                $shared.Unreachable[$name.ToLowerInvariant()] = $_.Exception.Message
                $shared.Missing.Add($name)
                [PSCustomObject]@{ Name = $name; Domain = $name; Server = ''; Ok = $false; Message = $_.Exception.Message }
            }
        })
    if (-not $shared.Contexts.Count) { throw $status[0].Message }
    $script:Context = $shared.Contexts[0]
    [PSCustomObject]@{
        Domain = @($shared.Contexts | ForEach-Object { $_.Domain }) -join ', '; DomainController = @($shared.Contexts | ForEach-Object { $_.Server }) -join ', '; Demo = [bool]$Demo; Domains = $status
    }
}

function Find-AuditDomain {
    <#
    .SYNOPSIS
        Lists the domains in your forest and the ones it trusts.
    #>
    [CmdletBinding()]
    param()
    $context = Get-AuditContext
    if ($context.Demo) {
        foreach ($name in 'corp.example', 'emea.corp.example', 'legacy.example') { [PSCustomObject]@{ Domain = $name; Source = $(if ($name -eq 'legacy.example') { 'Trusted domain' } else { 'Same forest' }) } }
        return
    }
    $seen = @{}
    foreach ($name in @((Get-ADForest -Server $context.Server -ErrorAction Stop).Domains)) { $seen[([string]$name).ToLowerInvariant()] = 'Same forest' }
    foreach ($trust in @(Get-ADTrust -Server $context.Server -Filter * -ErrorAction SilentlyContinue)) {
        $name = ([string]$trust.Target).ToLowerInvariant()
        # One-way trusts that only let them into us cannot be read from here.
        if ($name -and -not $seen.ContainsKey($name) -and [string]$trust.Direction -ne 'Inbound') { $seen[$name] = 'Trusted domain' }
    }
    $seen.Keys | Sort-Object | ForEach-Object { [PSCustomObject]@{ Domain = $_; Source = $seen[$_] } }
}

function Get-GroupAccess {
    <#
    .SYNOPSIS
        Everyone with access through a group, including people inside nested groups.
    .EXAMPLE
        Get-GroupAccess 'Finance-Share-RW' | Format-Table Name, Account, Access, Paths
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory, Position = 0)][string]$Group)
    $context = Get-AuditContext
    $context.Cache.Clear()
    Set-ContextExtra $context @()
    $access = Resolve-GroupAccess -Context $context -Identity $Group
    foreach ($check in $access.Checks) {
        if ($check.Result -ne 'Match') { Write-Warning "$($check.Group): $($check.Detail)" }
    }
    $now = [DateTime]::UtcNow
    foreach ($row in $access.Rows) {
        ConvertTo-AccessRow -Access $access -Row $row -PrivilegedMap @{} -StaleDays 90 -Now $now -ServicePattern (ConvertTo-ServicePattern $script:DefaultServicePrefix) |
            Select-Object Name, Account, EmployeeID, Kind, Status, Access, @{ n = 'Paths'; e = { $_.Paths -join ' | ' } }, Department, Manager
    }
}

function Get-UserGroupAccess {
    <#
    .SYNOPSIS
        Every group a user is in: directly, through nesting, and through their primary group.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory, Position = 0)][string]$User)
    $context = Get-AuditContext
    $account = Get-DirectoryUser -Context $context -Identity $User
    $direct = @{}
    foreach ($group in @(Get-DirectoryParentGroup -Context $context -DN $account.DN)) { $direct[$group.DN] = $true }
    $all = @{}
    foreach ($group in @(Get-DirectoryParentGroup -Context $context -DN $account.DN -Recurse)) { $all[$group.DN] = $group }
    $primary = Get-DirectoryGroup -Context $context -Identity $account.PrimaryGroupSid
    foreach ($group in @(Get-DirectoryParentGroup -Context $context -DN $primary.DN -Recurse)) { $all[$group.DN] = $group }
    $all[$primary.DN] = $primary

    $all.Values | Sort-Object Name | ForEach-Object {
        $type = 'Nested'
        if ($direct.ContainsKey($_.DN)) { $type = 'Direct' }
        if ($_.DN -eq $primary.DN) { $type = 'Primary group' }
        [PSCustomObject]@{ Group = $_.Name; Access = $type; Description = $_.Description; DN = $_.DN }
    }
}

function Test-GroupAccess {
    <#
    .SYNOPSIS
        Is this user in this group, directly or through nesting?
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory, Position = 0)][string]$Group, [Parameter(Mandatory, Position = 1)][string]$User)
    $context = Get-AuditContext
    $target = Get-DirectoryGroup -Context $context -Identity $Group
    $match = @(Get-UserGroupAccess -User $User | Where-Object { $_.DN -eq $target.DN })
    $access = 'None'
    if ($match.Count) { $access = $match[0].Access }
    [PSCustomObject]@{ User = $User; Group = $target.Name; IsMember = [bool]$match.Count; Access = $access }
}

function Get-AccountSummary {
    <#
    .SYNOPSIS
        The account details an auditor usually asks for.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory, Position = 0)][string]$User)
    $account = Get-DirectoryUser -Context (Get-AuditContext) -Identity $User
    [PSCustomObject][ordered]@{
        Name                 = $account.DisplayName
        Account              = $account.Account
        EmployeeID           = $account.EmployeeID
        Email                = $account.Email
        Enabled              = -not ($account.Control -band 0x2)
        LockedOut            = $account.LockedOut
        Title                = $account.Title
        Department           = $account.Department
        Office               = $account.Office
        Manager              = Get-NameFromDN $account.ManagerDN
        LastLogon            = Format-AuditDate $account.LastLogon
        LastBadPassword      = Format-AuditDate $account.LastBadPassword -Time
        PasswordSet          = Format-AuditDate $account.PasswordSet
        PasswordNeverExpires = [bool]($account.Control -band 0x10000)
        Expires              = Format-AuditDate $account.Expires
        Created              = Format-AuditDate $account.Created
        Changed              = Format-AuditDate $account.Changed
    }
}

function Resolve-DeviceAddress {
    <#
    .SYNOPSIS
        Looks up a device's IP addresses in DNS.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory, Position = 0)][string]$Device)
    [Net.Dns]::GetHostAddresses($Device) | ForEach-Object {
        [PSCustomObject]@{ Device = $Device; Address = $_.IPAddressToString }
    }
}
