# Writes a real .xlsx file without Excel. Every value is stored as text, so nothing from AD can run as a formula.

function ConvertTo-XmlText {
    param([string]$Text)
    if ($Text.Length -gt 32000) { $Text = $Text.Substring(0, 32000) + ' (cut)' }
    # Control characters are not allowed in XML.
    [Security.SecurityElement]::Escape(($Text -replace '[\x00-\x08\x0B\x0C\x0E-\x1F\uFFFE\uFFFF]', '' -replace '[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]', ''))
}

function Get-ColumnLetter {
    param([int]$Number)
    $text = ''
    while ($Number -gt 0) { $rest = ($Number - 1) % 26; $text = [string][char](65 + $rest) + $text; $Number = [int][Math]::Floor(($Number - $rest - 1) / 26) }
    $text
}

function New-SheetXml {
    # A sheet is @{ Name; Columns = @(@{ Key; Label; Width }); Rows; Decide }.
    param($Sheet)
    $columns = @($Sheet.Columns)
    $rows = @($Sheet.Rows)
    $last = Get-ColumnLetter $columns.Count
    $end = $rows.Count + 1
    $xml = New-Object Text.StringBuilder
    $null = $xml.Append('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetViews><sheetView workbookViewId="0" showGridLines="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews><sheetFormatPr defaultRowHeight="15"/><cols>')
    $number = 0
    foreach ($column in $columns) { $number++; $null = $xml.Append("<col min=`"$number`" max=`"$number`" width=`"$($column.Width)`" customWidth=`"1`"/>") }
    $null = $xml.Append('</cols><sheetData><row r="1" ht="24" customHeight="1">')
    foreach ($column in $columns) { $null = $xml.Append("<c s=`"1`" t=`"inlineStr`"><is><t>$(ConvertTo-XmlText $column.Label)</t></is></c>") }
    $null = $xml.Append('</row>')
    $styles = @{ High = 3; Failed = 3; Incomplete = 3; Review = 4; Info = 5; OK = 6; Match = 6; Complete = 6 }
    foreach ($row in $rows) {
        $null = $xml.Append('<row>')
        foreach ($column in $columns) {
            $text = [string]$row.($column.Key)
            $style = 2
            if ($column.Key -in 'Level', 'Result' -and $styles.ContainsKey($text)) { $style = $styles[$text] }
            if (-not $text) { $null = $xml.Append("<c s=`"$style`"/>") }
            else { $null = $xml.Append("<c s=`"$style`" t=`"inlineStr`"><is><t xml:space=`"preserve`">$(ConvertTo-XmlText $text)</t></is></c>") }
        }
        $null = $xml.Append('</row>')
    }
    $null = $xml.Append('</sheetData>')
    if ($rows.Count) { $null = $xml.Append("<autoFilter ref=`"A1:$last$end`"/>") }
    if ($Sheet.Decide -and $rows.Count) {
        $letter = Get-ColumnLetter (1 + [array]::IndexOf(@($columns | ForEach-Object { $_.Key }), 'Decision'))
        $null = $xml.Append("<dataValidations count=`"1`"><dataValidation type=`"list`" allowBlank=`"1`" showErrorMessage=`"1`" sqref=`"${letter}2:$letter$end`"><formula1>`"$($Sheet.Decide)`"</formula1></dataValidation></dataValidations>")
    }
    $null = $xml.Append('<pageMargins left="0.4" right="0.4" top="0.5" bottom="0.5" header="0.3" footer="0.3"/><pageSetup orientation="landscape" fitToHeight="0"/></worksheet>')
    $xml.ToString()
}

function Export-AuditWorkbook {
    param([object[]]$Sheets, [string]$Path)
    Add-Type -AssemblyName System.IO.Compression
    $main = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main'
    $rel = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships'
    $head = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    $types = ''; $list = ''; $links = ''; $names = ''
    $parts = [ordered]@{}
    $number = 0
    foreach ($sheet in $Sheets) {
        $number++
        $types += "<Override PartName=`"/xl/worksheets/sheet$number.xml`" ContentType=`"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml`"/>"
        $list += "<sheet name=`"$(ConvertTo-XmlText $sheet.Name)`" sheetId=`"$number`" r:id=`"rId$number`"/>"
        $links += "<Relationship Id=`"rId$number`" Type=`"$rel/worksheet`" Target=`"worksheets/sheet$number.xml`"/>"
        if (@($sheet.Rows).Count) { $names += "<definedName name=`"_xlnm._FilterDatabase`" localSheetId=`"$($number - 1)`" hidden=`"1`">'$($sheet.Name)'!`$A`$1:`$$(Get-ColumnLetter @($sheet.Columns).Count)`$$(@($sheet.Rows).Count + 1)</definedName>" }
        $parts["xl/worksheets/sheet$number.xml"] = New-SheetXml $sheet
    }
    $fill = { param($Color) "<fill><patternFill patternType=`"solid`"><fgColor rgb=`"FF$Color`"/><bgColor indexed=`"64`"/></patternFill></fill>" }
    $font = { param($Color, $Bold) "<font>$(if ($Bold) { '<b/>' })<sz val=`"11`"/><color rgb=`"FF$Color`"/><name val=`"Calibri`"/></font>" }
    $cell = { param($Font, $Fill) "<xf numFmtId=`"49`" fontId=`"$Font`" fillId=`"$Fill`" borderId=`"1`" xfId=`"0`" applyNumberFormat=`"1`" applyFont=`"1`" applyFill=`"1`" applyBorder=`"1`" applyAlignment=`"1`"><alignment vertical=`"top`" wrapText=`"1`"/></xf>" }
    $parts['xl/styles.xml'] = "$head<styleSheet xmlns=`"$main`"><fonts count=`"6`">" + (& $font '182033' $false) + (& $font 'FFFFFF' $true) + (& $font 'B81F38' $true) + (& $font '8A5700' $true) + (& $font '41618F' $true) + (& $font '1B6E4D' $true) +
    '</fonts><fills count="7"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill>' + (& $fill '1D2747') + (& $fill 'FBE6E9') + (& $fill 'FCEFD3') + (& $fill 'E4EBF5') + (& $fill 'DFF1E8') +
    '</fills><borders count="2"><border><left/><right/><top/><bottom/><diagonal/></border><border><left/><right/><top/><bottom style="thin"><color rgb="FFD5DBE6"/></bottom><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="7"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>' +
    (& $cell 1 2) + (& $cell 0 0) + (& $cell 2 3) + (& $cell 3 4) + (& $cell 4 5) + (& $cell 5 6) + '</cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>'
    $parts['xl/workbook.xml'] = "$head<workbook xmlns=`"$main`" xmlns:r=`"$rel`"><sheets>$list</sheets>$(if ($names) { "<definedNames>$names</definedNames>" })</workbook>"
    $parts['xl/_rels/workbook.xml.rels'] = "$head<Relationships xmlns=`"http://schemas.openxmlformats.org/package/2006/relationships`">$links<Relationship Id=`"rId$($number + 1)`" Type=`"$rel/styles`" Target=`"styles.xml`"/></Relationships>"
    $parts['_rels/.rels'] = "$head<Relationships xmlns=`"http://schemas.openxmlformats.org/package/2006/relationships`"><Relationship Id=`"rId1`" Type=`"$rel/officeDocument`" Target=`"xl/workbook.xml`"/></Relationships>"
    $parts['[Content_Types].xml'] = "$head<Types xmlns=`"http://schemas.openxmlformats.org/package/2006/content-types`"><Default Extension=`"rels`" ContentType=`"application/vnd.openxmlformats-package.relationships+xml`"/><Default Extension=`"xml`" ContentType=`"application/xml`"/><Override PartName=`"/xl/workbook.xml`" ContentType=`"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml`"/><Override PartName=`"/xl/styles.xml`" ContentType=`"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml`"/>$types</Types>"

    $stream = New-Object IO.FileStream($Path, [IO.FileMode]::Create)
    try {
        $archive = New-Object IO.Compression.ZipArchive($stream, [IO.Compression.ZipArchiveMode]::Create)
        try {
            # The content types part goes first, which some readers expect.
            foreach ($name in @('[Content_Types].xml') + @($parts.Keys | Where-Object { $_ -ne '[Content_Types].xml' })) {
                $writer = $archive.CreateEntry($name).Open()
                $bytes = $script:Utf8.GetBytes($parts[$name])
                $writer.Write($bytes, 0, $bytes.Length)
                $writer.Dispose()
            }
        }
        finally { $archive.Dispose() }
    }
    finally { $stream.Dispose() }
}
