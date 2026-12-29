# Reads lists people bring in: HR leaver lists and answered access reviews, as .xlsx or .csv.

$script:MaxImportSize = 60MB

function Read-WorkbookRow {
    # The first sheet of an .xlsx file as rows of text. No Excel needed, and nothing in the file is run.
    param([byte[]]$Bytes, [string]$SheetName)
    Add-Type -AssemblyName System.IO.Compression
    $stream = New-Object IO.MemoryStream(, $Bytes)
    try {
        try { $archive = New-Object IO.Compression.ZipArchive($stream, [IO.Compression.ZipArchiveMode]::Read) } catch { throw 'This is not an Excel .xlsx file. Save it as .xlsx or .csv and try again.' }
        $read = {
            param([string]$Part)
            $entry = $archive.GetEntry($Part)
            if (-not $entry) { return $null }
            if ($entry.Length -gt $script:MaxImportSize) { throw 'This workbook is too large to read.' }
            $settings = New-Object Xml.XmlReaderSettings
            $settings.DtdProcessing = [Xml.DtdProcessing]::Prohibit
            $settings.XmlResolver = $null
            $source = $entry.Open()
            try {
                $reader = [Xml.XmlReader]::Create($source, $settings)
                $document = New-Object Xml.XmlDocument
                $document.XmlResolver = $null
                $document.PreserveWhitespace = $true
                $document.Load($reader)
                return , $document
            }
            finally { $source.Dispose() }
        }
        $book = & $read 'xl/workbook.xml'
        if (-not $book) { throw 'This is not an Excel .xlsx file. Save it as .xlsx or .csv and try again.' }
        $sheets = @($book.SelectNodes('//*[local-name()="sheet"]'))
        $sheet = $sheets[0]
        if ($SheetName) { $sheet = @($sheets | Where-Object { $_.GetAttribute('name') -eq $SheetName })[0]; if (-not $sheet) { throw "The workbook has no sheet called $SheetName." } }
        $link = $sheet.GetAttribute('id', 'http://schemas.openxmlformats.org/officeDocument/2006/relationships')
        $target = @((& $read 'xl/_rels/workbook.xml.rels').SelectNodes('//*[local-name()="Relationship"]') | Where-Object { $_.GetAttribute('Id') -eq $link })[0].GetAttribute('Target')
        $part = "xl/$target"
        if ($target.StartsWith('/')) { $part = $target.Substring(1) }
        $words = New-Object System.Collections.Generic.List[string]
        $shared = & $read 'xl/sharedStrings.xml'
        if ($shared) { foreach ($item in $shared.SelectNodes('/*/*[local-name()="si"]')) { $words.Add((@($item.SelectNodes('*[local-name()="t"]|*[local-name()="r"]/*[local-name()="t"]') | ForEach-Object { $_.InnerText }) -join '')) } }
        foreach ($row in (& $read $part).SelectNodes('//*[local-name()="sheetData"]/*[local-name()="row"]')) {
            $cells = New-Object System.Collections.Generic.List[string]
            foreach ($cell in $row.SelectNodes('*[local-name()="c"]')) {
                $column = $cells.Count
                if ($cell.GetAttribute('r') -match '^([A-Z]{1,3})\d+$') { $column = 0; foreach ($letter in $Matches[1].ToCharArray()) { $column = $column * 26 + [int]$letter - 64 }; $column-- }
                while ($cells.Count -lt $column) { $cells.Add('') }
                $value = $cell.SelectSingleNode('*[local-name()="v"]')
                $text = ''
                switch ($cell.GetAttribute('t')) {
                    's' { if ($value) { $text = $words[[int]$value.InnerText] } }
                    'inlineStr' { $text = @($cell.SelectNodes('.//*[local-name()="t"]') | ForEach-Object { $_.InnerText }) -join '' }
                    default { if ($value) { $text = $value.InnerText } }
                }
                $cells.Add($text)
            }
            , $cells.ToArray()
        }
        $archive.Dispose()
    }
    finally { $stream.Dispose() }
}

function Read-ListRow {
    # Rows from an .xlsx or .csv file. Works out whether the CSV uses commas, semicolons or tabs.
    param([byte[]]$Bytes, [string]$Name)
    if ($Name -match '\.xlsx$') { return Read-WorkbookRow -Bytes $Bytes }
    if ($Name -notmatch '\.(csv|txt)$') { throw 'Choose an Excel (.xlsx) or CSV file.' }
    try { $text = (New-Object Text.UTF8Encoding($false, $true)).GetString($Bytes) } catch { $text = [Text.Encoding]::GetEncoding(1252).GetString($Bytes) }
    $text = $text.TrimStart([char]0xFEFF)
    $first = @($text -split "`r?`n")[0]
    $mark = @(',', ';', "`t" | Sort-Object { ($first -split [regex]::Escape($_)).Count } -Descending)[0]
    $row = New-Object System.Collections.Generic.List[string]
    $cell = New-Object Text.StringBuilder
    $quoted = $false
    for ($i = 0; $i -lt $text.Length; $i++) {
        $c = $text[$i]
        if ($quoted) {
            if ($c -ne '"') { $null = $cell.Append($c) }
            elseif ($i + 1 -lt $text.Length -and $text[$i + 1] -eq '"') { $null = $cell.Append('"'); $i++ }
            else { $quoted = $false }
        }
        elseif ($c -eq '"' -and $cell.Length -eq 0) { $quoted = $true }
        elseif ([string]$c -eq $mark) { $row.Add($cell.ToString()); $null = $cell.Clear() }
        elseif ($c -eq "`n") { $row.Add($cell.ToString()); $null = $cell.Clear(); , $row.ToArray(); $row.Clear() }
        elseif ($c -ne "`r") { $null = $cell.Append($c) }
    }
    if ($cell.Length -or $row.Count) { $row.Add($cell.ToString()); , $row.ToArray() }
}

function ConvertTo-LeaverList {
    # Finds the ID, name and leaving date columns. Says so when dates could be read two ways, and never guesses quietly.
    param($Rows, [ValidateSet('', 'Month', 'Day')][string]$DateOrder = '')
    $Rows = @($Rows | Where-Object { @($_ | Where-Object { ([string]$_).Trim() }).Count })
    if (-not $Rows.Count) { throw 'This file is empty.' }
    $head = @($Rows[0] | ForEach-Object { ([string]$_).Trim() })
    $find = { param([string[]]$Patterns, [int[]]$Not) foreach ($pattern in $Patterns) { for ($i = 0; $i -lt $head.Count; $i++) { if ($Not -notcontains $i -and $head[$i] -match $pattern) { return $i } } }; -1 }
    $id = & $find @('^(employee|emp|person(nel)?|staff|worker|associate)[ _.-]*(id|no|num|number|#)', '^(sam|user|login|account|network)[ _.-]*(account)?[ _.-]*(name|id)?$', 'e-?mail|upn', '^id$') @()
    $left = & $find @('term|left|leav|separation|last[ _-]*(day|working)|exit', 'end[ _-]*date', 'date') @($id)
    $name = & $find @('^(full|display|employee|preferred|legal|worker)?[ _-]*name$') @($id, $left)
    $start = 1
    if ($id -lt 0) {
        # A bare list of IDs, without a header row.
        if ($head.Count -le 2 -and $head[0] -and $head[0] -notmatch '\s') { $id = 0; $start = 0; $left = -1; if ($head.Count -eq 2) { $left = 1 } }
        else { throw 'No ID column was found. Name one column Employee ID, Account or Email, and another Leaving date.' }
    }
    $cell = { param($Row, [int]$At) if ($At -ge 0 -and $At -lt $Row.Count) { ([string]$Row[$At]).Trim() } else { '' } }
    $lines = @($Rows | Select-Object -Skip $start | Where-Object { & $cell $_ $id })
    if (-not $lines.Count) { throw 'There are no leavers in this file.' }
    if ($lines.Count -gt 20000) { throw 'Use a list of 20,000 leavers or fewer.' }
    $dates = @($lines | ForEach-Object { & $cell $_ $left })
    $dayFirst = $false; $monthFirst = $false; $slashed = 0
    foreach ($text in $dates) { if ($text -match '^(\d{1,2})[/.-](\d{1,2})[/.-](\d{4})') { $slashed++; if ([int]$Matches[1] -gt 12) { $dayFirst = $true }; if ([int]$Matches[2] -gt 12) { $monthFirst = $true } } }
    $order = $DateOrder
    if (-not $order) { if ($dayFirst -and -not $monthFirst) { $order = 'Day' } elseif ($monthFirst -and -not $dayFirst) { $order = 'Month' } }
    $unsure = $slashed -gt 0 -and -not $order
    if ($unsure) { $order = 'Month' }
    $unread = 0
    $people = @(for ($i = 0; $i -lt $lines.Count; $i++) {
            $when = ConvertFrom-ListDate $dates[$i] $order
            if ($dates[$i] -and -not $when) { $unread++ }
            [PSCustomObject]@{ Id = & $cell $lines[$i] $id; Name = & $cell $lines[$i] $name; Left = $when }
        })
    [PSCustomObject]@{ People = $people; Order = $order; Unsure = $unsure; Slashed = $slashed; Unread = $unread; NoDate = @($people | Where-Object { -not $_.Left }).Count; IdColumn = $(if ($start) { $head[$id] } else { 'First column' }); DateColumn = $(if ($left -ge 0 -and $start) { $head[$left] } else { '' }) }
}

function ConvertFrom-ListDate {
    param([string]$Text, [string]$Order)
    $culture = [Globalization.CultureInfo]::InvariantCulture
    $style = [Globalization.DateTimeStyles]'AssumeUniversal, AdjustToUniversal'
    $when = [DateTime]::MinValue
    if ($Text -match '^(\d{5})(\.\d+)?$') { return [DateTime]::SpecifyKind([DateTime]::FromOADate([double]::Parse($Matches[1], $culture)), 'Utc') }
    if ($Text -match '^(\d{4})-(\d{1,2})-(\d{1,2})') { $parts = $Matches[1], $Matches[2], $Matches[3] }
    elseif ($Text -match '^(\d{1,2})[/.-](\d{1,2})[/.-](\d{4})') { if ($Order -eq 'Day') { $parts = $Matches[3], $Matches[2], $Matches[1] } else { $parts = $Matches[3], $Matches[1], $Matches[2] } }
    elseif ([DateTime]::TryParseExact($Text, [string[]]('d MMM yyyy', 'd MMMM yyyy', 'MMM d, yyyy', 'MMMM d, yyyy', 'd-MMM-yyyy', 'd-MMM-yy', 'yyyyMMdd', 'yyyy/M/d'), $culture, $style, [ref]$when)) { return $when }
    else { return $null }
    if ([DateTime]::TryParseExact(('{0}-{1:00}-{2:00}' -f $parts[0], [int]$parts[1], [int]$parts[2]), 'yyyy-MM-dd', $culture, $style, [ref]$when)) { return $when }
    $null
}

function ConvertTo-NameList {
    # Names of users or groups from an Excel, CSV or text file. Uses the column that fits, or the first one.
    param($Rows, [ValidateSet('user', 'group')][string]$Kind)
    $Rows = @($Rows | Where-Object { @($_ | Where-Object { ([string]$_).Trim() }).Count })
    if (-not $Rows.Count) { throw 'This file is empty.' }
    $head = @($Rows[0] | ForEach-Object { ([string]$_).Trim() })
    $patterns = @('^(sam|user|login|account|network)[ _.-]*(account)?[ _.-]*(name|id)?$', '^(e-?mail|mail|upn|user ?principal ?name)([ _.-]*address)?$', '^(employee|emp|staff)[ _.-]*(id|no|number)$')
    if ($Kind -eq 'group') { $patterns = @('^(ad|security)?[ _.-]*(group|entitlement)s?[ _.-]*(name)?$', '^name$') }
    $at = -1
    foreach ($pattern in $patterns) { for ($i = 0; $i -lt $head.Count -and $at -lt 0; $i++) { if ($head[$i] -match $pattern) { $at = $i } } }
    $skip = 1
    $column = ''
    if ($at -ge 0) { $column = $head[$at] } else { $at = 0; $skip = 0 }
    $names = @($Rows | Select-Object -Skip $skip | ForEach-Object { if ($at -lt $_.Count) { ([string]$_[$at]).Trim() } } | Where-Object { $_ -and -not $_.StartsWith('#') } | Select-Object -Unique)
    if (-not $names.Count) { throw 'There are no names in this file.' }
    if ($names.Count -gt 500) { throw "This file has $($names.Count) names. Use 500 or fewer at a time." }
    [PSCustomObject]@{ Names = $names; Column = $column }
}
