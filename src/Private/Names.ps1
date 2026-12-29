# Helpers for distinguished names, LDAP filters and dates.

function Get-NameFromDN {
    # First name part of a DN, with escaping undone. Splitting on "," breaks "CN=Rahman\, Fyzur,OU=...".
    param([string]$DistinguishedName)
    if (-not $DistinguishedName) { return '' }
    if ($DistinguishedName -notmatch '^[^=]+=((?:\\.|[^,\\])*)') { return $DistinguishedName }
    $value = $Matches[1]
    $bytes = New-Object System.Collections.Generic.List[byte]
    $i = 0
    while ($i -lt $value.Length) {
        if ($value[$i] -eq '\' -and $i + 2 -lt $value.Length -and $value.Substring($i + 1, 2) -match '^[0-9A-Fa-f]{2}$') {
            $bytes.Add([Convert]::ToByte($value.Substring($i + 1, 2), 16)); $i += 3
        }
        else {
            if ($value[$i] -eq '\' -and $i + 1 -lt $value.Length) { $i++ }
            $length = 1
            if ([char]::IsHighSurrogate($value[$i]) -and $i + 1 -lt $value.Length) { $length = 2 }
            $bytes.AddRange([byte[]][Text.Encoding]::UTF8.GetBytes($value.Substring($i, $length))); $i += $length
        }
    }
    [Text.Encoding]::UTF8.GetString($bytes.ToArray())
}

function ConvertTo-LdapValue {
    # Escapes a value for use inside an LDAP filter (RFC 4515).
    param([string]$Value)
    $Value.Replace('\', '\5c').Replace('*', '\2a').Replace('(', '\28').Replace(')', '\29').Replace([string][char]0, '\00')
}

function ConvertFrom-FileTimeValue {
    # AD stores "never" as 0, as the largest Int64, or as nothing at all.
    param($Value)
    if ($null -eq $Value) { return $null }
    $number = [long]$Value
    if ($number -le 0 -or $number -ge 2650467743999999999) { return $null }
    [DateTime]::FromFileTimeUtc($number)
}

function ConvertTo-ServicePattern {
    # Turns name beginnings such as "svc-" into one safe expression.
    param([string[]]$Prefix)
    $parts = @($Prefix | Where-Object { $_ -and $_.Trim() } | ForEach-Object { [regex]::Escape($_.Trim()) })
    if (-not $parts.Count) { return '' }
    '^(?:' + ($parts -join '|') + ')'
}

function Format-AuditDate {
    param($Value, [switch]$Time)
    if ($null -eq $Value) { return '' }
    $format = 'yyyy-MM-dd'
    if ($Time) { $format = "yyyy-MM-dd HH:mm:ss 'UTC'" }
    ([DateTime]$Value).ToUniversalTime().ToString($format, [Globalization.CultureInfo]::InvariantCulture)
}
