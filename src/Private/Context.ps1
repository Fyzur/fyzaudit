# One context per domain. Contexts opened together share their caches, so a member from another domain is read once.

function Get-DnsFromDN {
    param([string]$DN)
    (@([regex]::Matches($DN, '(?i)(?:^|,)DC=([^,]+)') | ForEach-Object { $_.Groups[1].Value }) -join '.').ToLowerInvariant()
}

function New-SharedState {
    @{ Cache = @{}; Parents = @{}; Queries = New-Object System.Collections.Generic.List[object]; Known = @{}; Unreachable = @{}; Missing = New-Object System.Collections.Generic.List[string]; Contexts = New-Object System.Collections.Generic.List[object]; DemoState = $null }
}

function New-DomainContext {
    # Connects to one domain and pins one domain controller, so replication delay cannot make two queries disagree.
    param($Shared, [string]$Server, [bool]$Demo, [string[]]$Extra)
    $context = @{
        Demo = $null; Server = ''; Domain = ''; SearchBase = ''; SchemaBase = ''; Extra = @($Extra); DomainSid = ''; Usn = ''; Shared = $Shared
        Cache = $Shared.Cache; Parents = $Shared.Parents; Queries = $Shared.Queries; Known = $Shared.Known; Unreachable = $Shared.Unreachable; Missing = $Shared.Missing; Contexts = $Shared.Contexts
    }
    if ($Demo) {
        if (-not $Server) { $Server = 'corp.example' }
        $directory = $Shared.DemoState[$Server.ToLowerInvariant()]
        if (-not $directory) { throw "The domain $Server could not be reached." }
        $context.Demo = $directory
        $context.Server = "$($directory.Controller) (demo)"; $context.Domain = $Server.ToLowerInvariant(); $context.SearchBase = $directory.Base; $context.DomainSid = $directory.DomainSid; $context.Usn = '482113'
    }
    else {
        $where = @{}
        if ($Server) { $where.Server = $Server }
        $root = Get-ADRootDSE @where -ErrorAction Stop
        $context.Server = [string]$root.dnsHostName
        $domain = Get-ADDomain -Server $context.Server -ErrorAction Stop
        $context.Domain = ([string]$domain.DNSRoot).ToLowerInvariant()
        $context.DomainSid = [string]$domain.DomainSID
        $context.SearchBase = [string]$root.defaultNamingContext
        $context.SchemaBase = [string]$root.schemaNamingContext
        $context.Usn = [string]$root.highestCommittedUSN
    }
    $Shared.Known[$context.Domain] = $context
    $context
}

function Select-Context {
    # The context that owns a DN. Follows members into other domains of the forest when it can.
    param($Context, [string]$Identity, [switch]$Quiet)
    if (-not $Context.Shared) { return $Context }
    $dns = Get-DnsFromDN $Identity
    if (-not $dns -or $dns -eq $Context.Domain) { return $Context }
    if ($Context.Known.ContainsKey($dns)) { return $Context.Known[$dns] }
    if (-not $Context.Unreachable.ContainsKey($dns)) {
        try { return New-DomainContext -Shared $Context.Shared -Server $dns -Demo ([bool]$Context.Demo) -Extra $Context.Extra }
        catch { $Context.Unreachable[$dns] = $_.Exception.Message }
    }
    if ($Quiet) { return $null }
    throw "The domain $dns could not be reached."
}

function Set-ContextExtra {
    param($Context, [string[]]$Extra)
    $Context.Extra = @($Extra)
    if ($Context.Known) { foreach ($other in @($Context.Known.Values)) { $other.Extra = @($Extra) } }
}

function Get-SelectedContext {
    param($Context)
    if ($Context.Contexts -and $Context.Contexts.Count) { return $Context.Contexts.ToArray() }
    $Context
}

function Get-GroupLabel {
    # Two domains can both have a "Domain Admins", so groups outside the main domain carry their domain's name.
    param($Context, [string]$DN, [string]$Name)
    if (-not $Context.Shared) { return $Name }
    $dns = Get-DnsFromDN $DN
    if (-not $dns -or $dns -eq $Context.Contexts[0].Domain) { return $Name }
    "$Name ($dns)"
}
