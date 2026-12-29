<#
.SYNOPSIS
    Optional. Makes emea.corp.test on DC02, for the several-domains tests. Run it, let it restart, run it again.
#>
[CmdletBinding()]
param([string]$DomainController = '10.10.0.4', [string]$AdminName = 'labadmin')
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Lab.Common.ps1')
$lab = & (Join-Path $PSScriptRoot 'LabData.ps1')
Assert-LabAdmin
$child = "emea.$($lab.Domain)"
$system = Get-CimInstance Win32_ComputerSystem
if ($system.DomainRole -lt 4) {
    if ($system.PartOfDomain) { throw "This computer is already joined to $($system.Domain). Use a new, empty server." }
    if ($system.DomainRole -lt 2) { throw 'This is not Windows Server.' }
    Confirm-Lab "This turns $env:COMPUTERNAME into the domain controller of $child."
    $credential = Get-Credential -UserName "$($lab.NetBios)\$AdminName" -Message 'The administrator of the first lab domain'
    $recovery = Read-Host 'Choose a recovery password (you will not need it in the lab)' -AsSecureString
    Set-LabDns $DomainController
    Write-Step 'Installing Active Directory (about 5 minutes)'
    $null = Install-WindowsFeature AD-Domain-Services -IncludeManagementTools
    Install-ADDSDomain -NewDomainName 'emea' -NewDomainNetbiosName 'EMEA' -ParentDomainName $lab.Domain -DomainType ChildDomain -InstallDns -CreateDnsDelegation -DnsDelegationCredential $credential -Credential $credential -SafeModeAdministratorPassword $recovery -Force -NoRebootOnCompletion | Out-Null
    Write-Host "`nThe computer restarts now. Wait 5 minutes, sign in as EMEA\$env:USERNAME and run this script again." -ForegroundColor Green
    Restart-Computer -Force
    return
}
Import-Module ActiveDirectory
$domain = Get-ADDomain -Server 127.0.0.1
if ($domain.DNSRoot -ne $child) { throw "This is a domain controller of $($domain.DNSRoot), not of $child. Nothing was changed." }
Confirm-Lab "This plants security flaws in $child."
$password = Read-LabPassword $lab
$credential = Get-Credential -UserName "$($lab.NetBios)\$AdminName" -Message 'The administrator of the first lab domain'
# This server knows the names of its own domain. DC01 knows both.
Set-LabDns $DomainController, '127.0.0.1'
$at = @{ Server = '127.0.0.1' }
Write-Step 'Creating people and groups'
if (-not (Get-ADOrganizationalUnit @at -LDAPFilter "(ou=$($lab.Root))")) { New-ADOrganizationalUnit @at -Name $lab.Root -Path $domain.DistinguishedName -ProtectedFromAccidentalDeletion $false }
$path = "OU=$($lab.Root),$($domain.DistinguishedName)"
foreach ($person in @(@('jkeller', 'Keller, Jonas', 'Finance Manager'), @('srossi', 'Rossi, Sofia', 'Accountant'), @('mdubois', 'Dubois, Marc', 'Accountant'), @('svc-emeasql', 'svc-emeasql', ''))) {
    if (Get-ADObject @at -LDAPFilter "(sAMAccountName=$($person[0]))") { continue }
    $new = @{ Name = $person[1]; DisplayName = $person[1]; SamAccountName = $person[0]; AccountPassword = $password; Enabled = $true; Path = $path }
    if ($person[2]) { $new.Title = $person[2]; $new.Department = 'Finance'; $new.EmailAddress = "$($person[0])@$child" }
    New-ADUser @at @new
}
if (-not (Get-ADGroup @at -LDAPFilter '(sAMAccountName=EMEA-Finance)')) { New-ADGroup @at -Name 'EMEA-Finance' -SamAccountName 'EMEA-Finance' -GroupScope Global -Path $path -Description 'Finance team in Europe' -ManagedBy (Get-ADUser @at -Identity jkeller).DistinguishedName }
foreach ($member in 'jkeller', 'srossi', 'mdubois') { Add-LabMember 'EMEA-Finance' $member }
Set-ADUser @at -Identity 'svc-emeasql' -ServicePrincipalNames @{ Replace = @("MSSQLSvc/sql11.${child}:1433") }
Add-LabMember 'Domain Admins' 'svc-emeasql'
Write-Step "Adding them to Global-Reports in $($lab.Domain)"
$members = @((Get-ADGroup @at -Identity 'EMEA-Finance').DistinguishedName, (Get-ADUser @at -Identity 'jkeller').DistinguishedName)
$target = Get-ADGroup -Server $lab.Domain -Credential $credential -Identity 'Global-Reports' -Properties member
foreach ($member in $members) {
    if ($target.member -contains $member) { continue }
    # DC01 has to hear about the new people first, which can take a while.
    foreach ($try in 1..30) {
        try { Set-ADObject -Server $lab.Domain -Credential $credential -Identity $target.DistinguishedName -Add @{ member = $member }; break }
        catch {
            if ($try -eq 30) { throw "DC01 does not know $member yet. Wait 15 minutes and run this again. $($_.Exception.Message)" }
            Write-Host "  Waiting for DC01 to hear about the new people ($try of 30)"
            Start-Sleep -Seconds 30
        }
    }
}
Write-Host "`nThe second domain is ready. In FyzAudit on WS01, open Domains and select Find domains." -ForegroundColor Green
