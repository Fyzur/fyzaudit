<#
.SYNOPSIS
    Joins WS01 to the lab domain. Run it after DC01 is finished, let it restart, then run it again.
.DESCRIPTION
    You run FyzAudit on WS01, as real people would, and not on the domain controller.
.PARAMETER AdminName
    The administrator you made DC01 with. On your own virtual machine this is usually Administrator.
.PARAMETER DomainController
    The private address of DC01. In the Azure lab it is 10.10.0.4.
#>
[CmdletBinding()]
param([string]$DomainController = '10.10.0.4', [string]$AdminName = 'labadmin')
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Lab.Common.ps1')
$lab = & (Join-Path $PSScriptRoot 'LabData.ps1')
Assert-LabAdmin
$system = Get-CimInstance Win32_ComputerSystem
if ($system.DomainRole -ge 4) { throw 'This is a domain controller. Run this script on the workstation, WS01.' }
if (-not $system.PartOfDomain) {
    Confirm-Lab "This joins $env:COMPUTERNAME to $($lab.Domain) and restarts it."
    $credential = Get-Credential -UserName "$($lab.NetBios)\$AdminName" -Message 'The administrator of the lab domain'
    Write-Step 'Pointing this computer at the lab domain'
    Set-LabDns $DomainController
    try { $null = Resolve-DnsName "_ldap._tcp.dc._msdcs.$($lab.Domain)" -Type SRV }
    catch { throw "The domain was not found at $DomainController. Check that DC01 is running and finished, and that both machines are on the same network." }
    Write-Step 'Installing the Active Directory tools'
    # Windows Server and Windows 11 install the same tools in different ways.
    if (Get-Command Install-WindowsFeature -ErrorAction SilentlyContinue) { $null = Install-WindowsFeature RSAT-AD-PowerShell }
    else { $null = Add-WindowsCapability -Online -Name 'Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0' }
    Write-Step 'Joining the domain'
    Add-Computer -DomainName $lab.Domain -Credential $credential
    Write-Host "`nThe computer restarts now. Sign in again as $($lab.NetBios)\$AdminName and run this script once more." -ForegroundColor Green
    Restart-Computer -Force
    return
}
if ($system.Domain -ne $lab.Domain) { throw "This computer is joined to $($system.Domain), not to the lab. Nothing was changed." }
Write-Step 'Letting the test people sign in here'
$group = "$($lab.NetBios)\Lab-RemoteUsers"
try { Add-LocalGroupMember -Group 'Remote Desktop Users' -Member $group } catch { if ($_.FullyQualifiedErrorId -notlike 'MemberExists*') { throw } }
Write-Step 'Copying the test files'
$null = New-Item -ItemType Directory -Path $LabHome, 'C:\Audits' -Force
$files = New-Item -ItemType Directory -Path (Join-Path $LabHome 'files') -Force
Import-Module ActiveDirectory
Copy-Item -Path "\\$((Get-ADDomain).PDCEmulator)\LabFiles\*" -Destination $files.FullName -Recurse -Force
# Lets every test person save audits in the same folder.
$null = & icacls.exe 'C:\Audits' '/grant' '*S-1-5-11:(OI)(CI)M'
Write-Host "`nWS01 is ready. Put FyzAudit in C:\FyzAudit, then run .\4-Check-FyzAudit.ps1" -ForegroundColor Green
