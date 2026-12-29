# A running record of audits and changes. Each line carries the hash of the line before it, so an edited
# or deleted line shows up. Someone who can rewrite the whole file could still rebuild it, so send copies
# to a place they cannot edit if you rely on it as evidence.

$script:HistoryName = 'history.jsonl'

function Get-TextSha256 {
    param([string]$Text)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { [BitConverter]::ToString($sha.ComputeHash($script:Utf8.GetBytes($Text))).Replace('-', '').ToLowerInvariant() } finally { $sha.Dispose() }
}

function Get-RunIdentity {
    $name = [Environment]::UserName
    if ([Environment]::UserDomainName) { $name = "$([Environment]::UserDomainName)\$name" }
    $name
}

function Add-HistoryRecord {
    param([string]$Folder, [string]$Type, [string]$Summary, [string]$Result, $Detail = @{}, $Context)
    $null = [IO.Directory]::CreateDirectory($Folder)
    $file = Join-Path $Folder $script:HistoryName
    $stream = $null
    # Another window may be writing at the same moment, so wait briefly for the file.
    foreach ($try in 1..20) {
        try { $stream = New-Object IO.FileStream($file, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::Read); break }
        catch [IO.IOException] { if ($try -eq 20) { throw "The history file is in use or cannot be written: $file" }; Start-Sleep -Milliseconds 100 }
    }
    try {
        $reader = New-Object IO.StreamReader($stream, $script:Utf8)
        $last = ''
        while ($null -ne ($line = $reader.ReadLine())) { if ($line.Trim()) { $last = $line } }
        $previous = ''
        if ($last) { $previous = Get-TextSha256 $last }
        $record = [ordered]@{
            Id = [Guid]::NewGuid().ToString('N'); Time = Format-AuditDate ([DateTime]::UtcNow) -Time; User = Get-RunIdentity; Computer = [Environment]::MachineName
            Domain = [string]$Context.Domain; Demo = [bool]$Context.Demo; Type = $Type; Summary = $Summary; Result = $Result; Detail = $Detail; Previous = $previous
        }
        $bytes = $script:Utf8.GetBytes((ConvertTo-Json -InputObject $record -Depth 6 -Compress) + "`n")
        $null = $stream.Seek(0, [IO.SeekOrigin]::End)
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush()
    }
    finally { $stream.Dispose() }
    $record.Id
}

function Get-AuditHistory {
    <#
    .SYNOPSIS
        Reads the history of audits and changes, and checks that no line was edited or removed.
    .PARAMETER Path
        The folder your audits are saved in.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory, Position = 0)][string]$Path)
    $file = Join-Path $Path $script:HistoryName
    $records = New-Object System.Collections.Generic.List[object]
    $intact = $true
    if (Test-Path -LiteralPath $file) {
        $previous = ''
        foreach ($line in [IO.File]::ReadAllLines($file, $script:Utf8)) {
            if (-not $line.Trim()) { continue }
            try { $record = $line | ConvertFrom-Json } catch { $intact = $false; $previous = Get-TextSha256 $line; continue }
            if ([string]$record.Previous -ne $previous) { $intact = $false }
            $previous = Get-TextSha256 $line
            $records.Add($record)
        }
    }
    $records.Reverse()
    [PSCustomObject]@{ Intact = $intact; Records = $records.ToArray() }
}
