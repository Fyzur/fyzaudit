<#
.SYNOPSIS
    FyzAudit: Active Directory audits and access cleanup.
.DESCRIPTION
    Run it with no options to open the window. Give it an audit type to run one straight away, for example
    from a scheduled task. Audits run this way never change anything in AD.
.EXAMPLE
    .\FyzAudit.ps1
.EXAMPLE
    .\FyzAudit.ps1 -ReadOnly
    Open the window with every change turned off.
.EXAMPLE
    .\FyzAudit.ps1 -Type Service -OutputPath C:\Audits -NoOpen
.EXAMPLE
    .\FyzAudit.ps1 -Saved 'Monthly service accounts' -NoOpen
    Run an audit you saved in the window. Good for a scheduled task.
.EXAMPLE
    .\FyzAudit.ps1 -Type Leaver -LeaverFile .\leavers.xlsx -DateOrder Month
.EXAMPLE
    .\FyzAudit.ps1 -Type Service -Server corp.example, emea.corp.example -Framework ISO27001
.EXAMPLE
    .\FyzAudit.ps1 -Type Group -NameFile .\groups.txt -OutputPath C:\Audits
#>
[CmdletBinding()]
param(
    [ValidateSet('Group', 'User', 'Service', 'Admin', 'Inactive', 'Disabled', 'GroupHealth', 'Leaver', 'Privilege', 'Domain')][string]$Type,
    [string]$Saved,
    [string[]]$Name,
    [string]$NameFile,
    [string[]]$Server,
    [string]$OutputPath,
    [ValidateRange(15, 3650)][int]$StaleDays = 90,
    [ValidateRange(15, 3650)][int]$PasswordDays = 365,
    [string[]]$ServicePrefix,
    [string]$SearchBase,
    [ValidateSet('Users', 'Computers', 'Both')][string]$Include = 'Users',
    [string[]]$Property,
    [string[]]$ExtraProperty,
    [string]$Title,
    [string]$LeaverFile,
    [ValidateSet('Month', 'Day')][string]$DateOrder,
    [ValidateRange(0, 365)][int]$GraceDays = 1,
    [string[]]$Pair,
    [string[]]$Finding,
    [ValidateSet('ISO27001', 'PCIDSS', 'SOX', 'CIS')][string]$Framework,
    [switch]$IncludeNeverExpires,
    [switch]$Demo,
    [switch]$ReadOnly,
    [switch]$NoOpen
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'src/FyzAudit.psd1') -Force

# Semicolons and commas both separate names, because "powershell -File" passes a list as one word.
$Server = @($Server -split '[;,]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
if (-not $Type -and -not $Saved) {
    if ($Name -or $NameFile) { throw 'Add -Type Group or -Type User to say what the names are.' }
    Start-AuditApp -Server $Server -Demo:$Demo -OutputPath $OutputPath -ReadOnly:$ReadOnly
    return
}

$connected = Connect-AuditDirectory -Server $Server -Demo:$Demo
Write-Host "Connected to $($connected.Domain) through $($connected.DomainController)." -ForegroundColor Cyan

if ($Saved) {
    if ($Type) { throw 'Use -Saved or -Type, not both.' }
    if (-not $OutputPath) { $OutputPath = Get-AuditFolder }
    $audit = Get-SavedAudit -Name $Saved -Path $OutputPath
    $audit.OutputPath = $OutputPath
    $Type = $audit.Type
}
else { $audit = @{ Type = $Type; StaleDays = $StaleDays; PasswordDays = $PasswordDays; Include = $Include; IncludeNeverExpires = $IncludeNeverExpires; GraceDays = $GraceDays } }
foreach ($option in 'OutputPath', 'ServicePrefix', 'SearchBase', 'Property', 'ExtraProperty', 'Title', 'Pair', 'Finding', 'Framework') {
    if ($PSBoundParameters.ContainsKey($option)) { $audit[$option] = $PSBoundParameters[$option] }
}
# Semicolons also separate names, because "powershell -File" passes a comma list as one word.
$names = @($Name -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
if ($NameFile) { $names += @(Get-Content -LiteralPath $NameFile -Encoding UTF8 | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') }) }
if ($Type -eq 'Leaver') {
    if (-not $LeaverFile) { throw 'Add -LeaverFile with the list from HR.' }
    $audit.Leaver = @(Import-LeaverList -Path $LeaverFile -DateOrder $DateOrder)
}
if (-not $Saved -and $Type -eq 'Group') { $audit.Group = $names }
if (-not $Saved -and $Type -eq 'User') { $audit.User = $names }

$package = New-AuditPackage @audit
$color = 'Green'
if ($package.Result -ne 'Complete') { $color = 'Yellow' }
Write-Host "Data check: $($package.Result)" -ForegroundColor $color
Write-Host "$($package.Accounts) results. $($package.High) need attention first."
if ($package.Changes) { Write-Host "$($package.Changes) changes since the last time. See the Changes page of the report." }
foreach ($text in $package.Warnings) { Write-Host "Note: $text" -ForegroundColor Yellow }
Write-Host "Saved in: $($package.Folder)"
Write-Host "Manifest hash (keep this with your ticket): $($package.ManifestHash)"
if (-not $NoOpen) { Invoke-Item -LiteralPath $package.Report }
