# The one place the product name is set.
$script:ToolName = 'FyzAudit'
$script:ToolVersion = '2.2.0'
$script:ModuleRoot = $PSScriptRoot
$script:DefaultServicePrefix = @('svc', 'sa-', 'sa_')
$script:Context = $null

foreach ($folder in 'Private', 'Public') {
    foreach ($file in Get-ChildItem -Path (Join-Path $PSScriptRoot $folder) -Filter '*.ps1' | Sort-Object Name) {
        . $file.FullName
    }
}
