# Writes the review package to disk.

$script:Utf8Bom = New-Object System.Text.UTF8Encoding($true)
$script:Utf8 = New-Object System.Text.UTF8Encoding($false)

function ConvertTo-SafeCell {
    # A cell starting with = + - @ can run as a formula in Excel, and AD fields can hold anything.
    param($Value)
    $text = [string]$Value
    if ($text -match '^[=+\-@\t\r]') { return "'" + $text }
    $text
}

function Export-SafeCsv {
    param([object[]]$Rows, [string[]]$Columns, [string]$Path, [string[]]$Labels = $Columns)
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add((@($Labels | ForEach-Object { '"' + $_.Replace('"', '""') + '"' }) -join ','))
    foreach ($row in $Rows) {
        $lines.Add((@($Columns | ForEach-Object { '"' + (ConvertTo-SafeCell $row.$_).Replace('"', '""') + '"' }) -join ','))
    }
    # The byte order mark makes Excel show names like Zoe with accents correctly.
    [IO.File]::WriteAllText($Path, ($lines -join "`r`n") + "`r`n", $script:Utf8Bom)
}

function Get-FileSha256 {
    param([string]$Path)
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Add-ReportFont {
    # Puts the font inside the page, so it looks the same everywhere and nothing is downloaded.
    param([string]$Css)
    $read = { param($Name) [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $script:ModuleRoot "fonts/$Name"))) }
    $Css.Replace('/*FONTX*/', (& $read 'font-ext.woff2')).Replace('/*FONT*/', (& $read 'font.woff2'))
}

function Write-ReviewReport {
    param($Data, [string]$Path)
    $folder = Join-Path (Split-Path $PSScriptRoot -Parent) 'report'
    $html = [IO.File]::ReadAllText((Join-Path $folder 'report.html'), $script:Utf8)
    $css = [IO.File]::ReadAllText((Join-Path $folder 'report.css'), $script:Utf8)
    $js = [IO.File]::ReadAllText((Join-Path $folder 'report.js'), $script:Utf8)
    $css = Add-ReportFont $css
    # Escaping "<" means nothing stored in AD can close the script block and run in the report.
    $json = (ConvertTo-Json -InputObject $Data -Depth 8 -Compress).Replace('<', '\u003c')
    $html = $html.Replace('/*CSS*/', $css).Replace('/*JS*/', $js).Replace('/*DATA*/', $json)
    [IO.File]::WriteAllText($Path, $html, $script:Utf8)
}
