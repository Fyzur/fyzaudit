function Start-AuditApp {
    <#
    .SYNOPSIS
        Opens the desktop window: choose an audit, run it, read the report and fix access.
    .DESCRIPTION
        The window talks only to this PowerShell process, on this computer. It closes by itself
        a few minutes after the window is closed.
    .PARAMETER ReadOnly
        Turn off every change. For people who should only audit.
    .PARAMETER NoWindow
        Print the address instead of opening a window.
    #>
    [CmdletBinding()]
    param([string[]]$Server, [switch]$Demo, [string]$OutputPath, [switch]$ReadOnly, [switch]$NoWindow)
    if ($OutputPath) { $OutputPath = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($OutputPath) }
    else {
        $OutputPath = Get-AuditFolder
    }
    $session = New-AppSession -Server $Server -Demo ([bool]$Demo) -OutputPath $OutputPath -ReadOnly ([bool]$ReadOnly)

    $probe = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0)
    $probe.Start(); $port = $probe.LocalEndpoint.Port; $probe.Stop()
    $listener = New-Object Net.HttpListener
    $listener.Prefixes.Add("http://localhost:$port/")
    $listener.Start()
    $address = "http://localhost:$port/?key=$($session.Key)"
    try {
        if ($NoWindow) { Write-Host $address }
        else {
            Open-AppWindow $address
            Write-Host "$script:ToolName is open in its own window. Keep this one open while you use it."
        }
        # The page checks in every 20 seconds. Counting waits, not clock time, means sleep does not close the tool.
        $quiet = 0
        $pending = $listener.GetContextAsync()
        while (-not $session.Quit) {
            if ($pending.Wait(250)) {
                $quiet = 0
                $current = $pending.Result
                $pending = $listener.GetContextAsync()
                try { Invoke-AppRequest -Session $session -Context $current }
                catch { Write-Verbose "Request failed: $($_.Exception.Message)" }
            }
            elseif (-not $session.Job) { $quiet += 250 }
            elseif ($session.Job.Handle.IsCompleted) { $quiet += 250 }
            if ($quiet -ge 240000) { break }
        }
    }
    finally {
        if ($session.Job) { $session.Job.Worker.Stop(); $session.Job.Worker.Dispose() }
        $listener.Close()
    }
}

function Get-AuditFolder {
    <#
    .SYNOPSIS
        The folder audits are saved in when you do not choose one.
    #>
    [CmdletBinding()]
    param()
    $documents = [Environment]::GetFolderPath('MyDocuments')
    if (-not $documents) { $documents = $HOME }
    Join-Path $documents 'FyzAudit'
}

function Get-SavedAudit {
    <#
    .SYNOPSIS
        Lists the audits you saved, or returns the options of one so you can run it again.
    .EXAMPLE
        $audit = Get-SavedAudit -Name 'Monthly service accounts'
        New-AuditPackage @audit -OutputPath C:\Audits
    #>
    [CmdletBinding()]
    param([Parameter(Position = 0)][string]$Name, [string]$Path = (Get-AuditFolder))
    $saved = @((Get-AuditLibrary $Path).audits)
    if (-not $Name) { return $saved | ForEach-Object { [PSCustomObject]@{ Name = $_.name; Type = $_.options.type; EveryDays = $_.every } } }
    $item = @($saved | Where-Object { $_.name -eq $Name })[0]
    if (-not $item) { throw "There is no saved audit called '$Name' in $Path." }
    $audit = ConvertTo-AuditOption $item.options
    $audit.SavedId = [string]$item.id
    if (-not $audit.Title) { $audit.Title = [string]$item.name }
    $audit
}

function Import-LeaverList {
    <#
    .SYNOPSIS
        Reads a list of leavers from HR, as Excel or CSV. It needs an ID column and a leaving date.
    .PARAMETER DateOrder
        Month for 12/31/2026, Day for 31/12/2026. Needed only when the dates could be read both ways.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory, Position = 0)][string]$Path, [ValidateSet('', 'Month', 'Day')][string]$DateOrder = '')
    $file = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($Path)
    $list = ConvertTo-LeaverList -Rows @(Read-ListRow -Bytes ([IO.File]::ReadAllBytes($file)) -Name $file) -DateOrder $DateOrder
    if ($list.Unsure) { throw 'The dates could be month first or day first. Add -DateOrder Month or -DateOrder Day.' }
    if ($list.Unread) { throw "$($list.Unread) dates could not be read. Write them as 2026-12-31." }
    $list.People
}
