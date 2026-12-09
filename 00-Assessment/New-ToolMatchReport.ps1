<#
.SYNOPSIS
    Builds a tenant-to-tool match report (ToolMatch.html) from an inventory folder.

.DESCRIPTION
    Offline and read-only. Reads summary.json and the CSV attachments produced by
    Collect-TenantInventory.ps1, turns them into "evidence" counts per workload
    (Get-TenantEvidence), applies the weight rules from
    tools\ToolMatch.WorkloadMap.psd1 (New-TenantProfile), writes
    ToolMatch.profile.json next to the output, then renders a customer-confidential
    comparison page via tools\New-SaaSComparisonHtml.ps1 -TenantProfilePath.

    Output must live under the gitignored customers\<name>\ tree (or outside the
    repo): both the HTML and the profile JSON are guarded by
    Assert-CustomerDataPath before anything is read or written.

    Any metric or CSV the inventory does not hold becomes an "Unknown" row, never
    a 0 - the report does not guess.

.PARAMETER InventoryPath
    Folder produced by Collect-TenantInventory.ps1 (contains summary.json and
    attachments\).

.PARAMETER OutFile
    Output HTML path. Default: <InventoryPath>\ToolMatch.html.

.EXAMPLE
    .\New-ToolMatchReport.ps1 -InventoryPath .\customers\contoso\inventory\Inventory_contoso_Source_20261125_143932
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$InventoryPath,

    [string]$OutFile
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..\tools\Common.psm1') -Force

if (-not $OutFile) { $OutFile = Join-Path $InventoryPath 'ToolMatch.html' }
$ProfilePath = Join-Path (Split-Path -Parent $OutFile) 'ToolMatch.profile.json'
# Refuse repo-internal output paths before reading anything
Assert-CustomerDataPath -Path $OutFile
Assert-CustomerDataPath -Path $ProfilePath

function ConvertTo-InvNum {
    param([object]$Value)
    if ($null -eq $Value -or "$Value" -eq '') { return 0.0 }
    $n = 0.0
    if ([double]::TryParse("$Value".Replace(',', '.'), [System.Globalization.NumberStyles]::Any,
            [System.Globalization.CultureInfo]::InvariantCulture, [ref]$n)) { return $n }
    return 0.0
}

function Get-TenantEvidence {
    <#
    .SYNOPSIS
        Maps an inventory folder to evidence counts per WorkloadMap Evidence key.
        Returns ordered hashtable: key -> @{ Count; Unknown; Reason } plus
        '_flags' -> @{ concealedReports }. Missing metrics/CSVs produce
        Unknown entries naming the missing source, never 0.
    #>
    param([Parameter(Mandatory)][string]$InventoryPath)

    $sumPath = Join-Path $InventoryPath 'summary.json'
    if (-not (Test-Path $sumPath)) { throw "summary.json not found in $InventoryPath" }
    $summary = Get-Content -Raw $sumPath | ConvertFrom-Json
    $m = $summary.metrics
    if ($null -eq $m) { throw "summary.json in $InventoryPath has no .metrics object" }
    $att = Join-Path $InventoryPath 'attachments'

    $ev = [ordered]@{}
    function Get-Met([string]$Name) {
        $p = $m.PSObject.Properties[$Name]
        if ($p) { return $p.Value }
        return $null
    }
    function Get-Sub($Obj, [string]$Name) {
        # Tolerant nested access (StrictMode-safe): missing property -> 0.
        if ($null -eq $Obj) { return 0.0 }
        $p = $Obj.PSObject.Properties[$Name]
        if ($p) { return ConvertTo-InvNum $p.Value }
        return 0.0
    }
    function Set-Ev([string]$Key, $Value, [string]$Source) {
        if ($null -eq $Value) {
            $ev[$Key] = [pscustomobject]@{ Count = $null; Unknown = $true; Reason = "$Source not collected (missing metric or CSV)" }
        } else {
            $ev[$Key] = [pscustomobject]@{ Count = [double]$Value; Unknown = $false; Reason = $null }
        }
    }
    function Set-EvUnknown([string]$Key, [string]$Reason) {
        $ev[$Key] = [pscustomobject]@{ Count = $null; Unknown = $true; Reason = $Reason }
    }
    function Import-AttCsv([string]$Name) {
        $p = Join-Path $att $Name
        if (Test-Path $p) { return @(Import-Csv $p) }
        return @()
    }
    function Get-Col($Row, [string]$Name) {
        # Tolerant CSV cell access (StrictMode-safe): missing column -> $null.
        $p = $Row.PSObject.Properties[$Name]
        if ($p) { return $p.Value }
        return $null
    }
    function Measure-CsvColumn($Rows, [string]$Column) {
        $t = 0.0
        foreach ($r in $Rows) { $t += ConvertTo-InvNum (Get-Col $r $Column) }
        return $t
    }

    # ---- Identity
    $member = Get-Met 'memberCount'; $synced = Get-Met 'syncedUserCount'
    Set-Ev 'cloudUsers' ($(if ($null -ne $member -and $null -ne $synced) { ConvertTo-InvNum $member - (ConvertTo-InvNum $synced) })) 'memberCount/syncedUserCount'
    Set-Ev 'syncedUsers' (Get-Met 'syncedUserCount') 'syncedUserCount'
    Set-Ev 'guests' (Get-Met 'guestCount') 'guestCount'
    $gbt = Get-Met 'groupsByType'
    Set-Ev 'securityGroups' ($(if ($null -ne $gbt) { (Get-Sub $gbt 'Security') + (Get-Sub $gbt 'MailEnabledSecurity') })) 'groupsByType'
    Set-Ev 'm365Groups' ($(if ($null -ne $gbt) { Get-Sub $gbt 'Microsoft365' })) 'groupsByType'
    $dl = Get-Met 'distributionGroupCount'; $ddl = Get-Met 'dynamicDistributionGroupCount'
    Set-Ev 'distributionLists' ($(if ($null -ne $dl -or $null -ne $ddl) { (ConvertTo-InvNum $dl) + (ConvertTo-InvNum $ddl) })) 'distributionGroupCount'
    Set-Ev 'devices' (Get-Met 'entraDeviceCount') 'entraDeviceCount'

    # ---- Exchange
    $mbt = Get-Met 'mailboxesByType'
    Set-Ev 'userMailboxes'      ($(if ($null -ne $mbt) { Get-Sub $mbt 'UserMailbox' })) 'mailboxesByType'
    Set-Ev 'sharedMailboxes'    ($(if ($null -ne $mbt) { Get-Sub $mbt 'SharedMailbox' })) 'mailboxesByType'
    Set-Ev 'resourceMailboxes'  ($(if ($null -ne $mbt) { (Get-Sub $mbt 'RoomMailbox') + (Get-Sub $mbt 'EquipmentMailbox') })) 'mailboxesByType'
    Set-Ev 'archives' (Get-Met 'archiveMailboxCount') 'archiveMailboxCount'
    $aex = Get-Met 'autoExpandingArchiveCount'; $aux = Get-Met 'auxArchiveMailboxCount'
    Set-Ev 'autoExpandingArchives' ($(if ($null -ne $aex) { (ConvertTo-InvNum $aex) + (ConvertTo-InvNum $aux) })) 'autoExpandingArchiveCount'
    if ((Get-Met 'publicFoldersEnabled') -eq $true) {
        $pf = Import-AttCsv 'PublicFolderMailboxes.csv'
        if ($pf.Count -eq 0 -and -not (Test-Path (Join-Path $att 'PublicFolderMailboxes.csv'))) {
            Set-EvUnknown 'publicFolderMailboxes' 'attachments\PublicFolderMailboxes.csv not collected'
        } else { Set-Ev 'publicFolderMailboxes' $pf.Count 'PublicFolderMailboxes.csv' }
    } else { Set-Ev 'publicFolderMailboxes' 0 'publicFoldersEnabled' }
    $mp = Import-AttCsv 'MailboxPermissions.csv'; $sa = Import-AttCsv 'SendAsPermissions.csv'
    if (-not (Test-Path (Join-Path $att 'MailboxPermissions.csv')) -or -not (Test-Path (Join-Path $att 'SendAsPermissions.csv'))) {
        Set-EvUnknown 'mailboxPermissions' 'attachments\MailboxPermissions.csv or SendAsPermissions.csv not collected'
    } else { Set-Ev 'mailboxPermissions' ($mp.Count + $sa.Count) 'MailboxPermissions.csv + SendAsPermissions.csv' }
    if ((Get-Met 'holdsUnknown') -eq $true) {
        Set-EvUnknown 'mailboxesOnHold' 'hold collection incomplete (holdsUnknown)'
    } else { Set-Ev 'mailboxesOnHold' (Get-Met 'mailboxesWithHolds') 'mailboxesWithHolds' }

    # ---- OneDrive / SharePoint
    Set-Ev 'oneDrives' (Get-Met 'oneDriveCount') 'oneDriveCount'
    Set-Ev 'sites' (Get-Met 'sharePointSiteCount') 'sharePointSiteCount'

    # ---- Teams
    Set-Ev 'teams' (Get-Met 'teamCount') 'teamCount'
    Set-Ev 'standardChannels' (Get-Met 'standardChannelCount') 'standardChannelCount'
    Set-Ev 'privateChannels' (Get-Met 'privateChannelCount') 'privateChannelCount'
    Set-Ev 'sharedChannels' (Get-Met 'sharedChannelCount') 'sharedChannelCount'
    $teamsCsv = if (Test-Path (Join-Path $att 'UsageTeamsActivityD180.csv')) { 'UsageTeamsActivityD180.csv' }
                elseif (Test-Path (Join-Path $att 'UsageTeamsActivity.csv')) { 'UsageTeamsActivity.csv' } else { $null }
    if ($null -eq $teamsCsv) {
        foreach ($k in 'channelMessages', 'privateChatMessages', 'meetings') {
            Set-EvUnknown $k 'attachments\UsageTeamsActivity(D180).csv not collected'
        }
    } else {
        $tu = Import-AttCsv $teamsCsv
        Set-Ev 'channelMessages'     (Measure-CsvColumn $tu 'Team Chat Message Count') $teamsCsv
        Set-Ev 'privateChatMessages' (Measure-CsvColumn $tu 'Private Chat Message Count') $teamsCsv
        Set-Ev 'meetings'            (Measure-CsvColumn $tu 'Meeting Count') $teamsCsv
    }
    Set-Ev 'teamsCustomApps' (Get-Met 'teamsCustomAppCount') 'teamsCustomAppCount'
    $pp = Get-Met 'plannerPlanCount'
    if ($null -eq $pp) { Set-EvUnknown 'plannerPlans' 'plannerPlanCount missing from summary.json metrics' }
    else {
        $col = Import-AttCsv 'Collectors.csv' | Where-Object { (Get-Col $_ 'Collector') -eq 'PlannerPlans' } | Select-Object -First 1
        if ($col -and (Get-Col $col 'Completeness') -ne 'Complete') {
            Set-EvUnknown 'plannerPlans' 'Planner collector partial - delegated collection may undercount'
        } else { Set-Ev 'plannerPlans' $pp 'plannerPlanCount' }
    }
    if (Test-Path (Join-Path $att 'Licenses.csv')) {
        $lic = Import-AttCsv 'Licenses.csv'
        $edu = 0.0
        foreach ($r in $lic) { if ("$(Get-Col $r 'SkuPartNumber')" -match 'EDU|STUDENT|FACULTY') { $edu += ConvertTo-InvNum (Get-Col $r 'ConsumedUnits') } }
        Set-Ev 'educationLicenses' $edu 'Licenses.csv'
    } else { Set-EvUnknown 'educationLicenses' 'attachments\Licenses.csv not collected' }

    # ---- Other workloads
    Set-Ev 'powerApps' (Get-Met 'powerAppCount') 'powerAppCount'
    Set-Ev 'flows' (Get-Met 'powerAutomateFlowCount') 'powerAutomateFlowCount'
    $pbw = Get-Met 'powerBiWorkspaceCount'
    if ($null -eq $pbw) {
        $reason = 'powerBiWorkspaceCount missing from summary.json metrics'
        if ($summary.skippedSections -and $summary.skippedSections.PowerBI) { $reason = "PowerBI skipped: $($summary.skippedSections.PowerBI)" }
        Set-EvUnknown 'powerBiWorkspaces' $reason
    } else { Set-Ev 'powerBiWorkspaces' $pbw 'powerBiWorkspaceCount' }
    if (Test-Path (Join-Path $att 'UsageYammer.csv')) {
        Set-Ev 'vivaEngagePosts' (Measure-CsvColumn (Import-AttCsv 'UsageYammer.csv') 'Posted Count') 'UsageYammer.csv'
    } else { Set-EvUnknown 'vivaEngagePosts' 'attachments\UsageYammer.csv not collected' }
    Set-Ev 'bookingsMailboxes' (Get-Met 'bookingsMailboxCount') 'bookingsMailboxCount'
    $ipt = Get-Met 'intunePoliciesByType'
    if ($null -eq $ipt) { Set-Ev 'intunePolicies' $null 'intunePoliciesByType' }
    else {
        $t = 0.0
        foreach ($prop in $ipt.PSObject.Properties) { $t += ConvertTo-InvNum $prop.Value }
        Set-Ev 'intunePolicies' $t 'intunePoliciesByType'
    }

    $ev['_flags'] = [pscustomobject]@{ concealedReports = ((Get-Met 'concealedReports') -eq $true) }
    return $ev
}

function New-TenantProfile {
    <#
    .SYNOPSIS
        Applies the WorkloadMap weight rules to tenant evidence. Returns the
        profile embedded in the generated page - display name and collection
        date only, never tenant IDs, domains or UPNs.
    #>
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$Evidence,
        [Parameter(Mandatory)]$WorkloadMap,
        [Parameter(Mandatory)]$Summary
    )

    $rows = [ordered]@{}
    foreach ($key in $WorkloadMap.Rows.Keys) {
        $cfg = $WorkloadMap.Rows[$key]
        $status = 'Unknown'; $weight = 0; $count = $null; $reason = $null; $unit = $cfg['Unit']
        if ($cfg['Exclude']) { $status = 'Excluded'; $reason = $cfg['Reason'] }
        elseif ($cfg['NoSignal']) { $status = 'Unknown'; $reason = $cfg['Reason'] }
        else {
            $e = $Evidence[$cfg['Evidence']]
            if ($null -eq $e) { throw "Evidence key '$($cfg['Evidence'])' (row '$key') was not produced by Get-TenantEvidence" }
            $count = $e.Count; $reason = $e.Reason
            if ($e.Unknown) { $status = 'Unknown' }
            elseif ($e.Count -le 0) { $status = 'NotUsed' }
            else {
                $status = 'InUse'
                if ($cfg['Fixed']) { $weight = [int]$cfg['Fixed'] }
                elseif ($cfg['Critical'] -and $e.Count -ge $cfg['Critical']) { $weight = 3 }
                elseif ($cfg['High'] -and $e.Count -ge $cfg['High']) { $weight = 2 }
                else { $weight = 1 }
            }
        }
        $rows[$key] = [ordered]@{ status = $status; weight = $weight; count = $count; unit = $unit; reason = $reason }
    }

    $fidSel = [System.Collections.Generic.List[int]]::new()
    foreach ($ek in $WorkloadMap.Fidelity.Keys) {
        $e = $Evidence[$ek]
        if ($e -and -not $e.Unknown -and $e.Count -gt 0) {
            foreach ($n in $WorkloadMap.Fidelity[$ek]) { $fidSel.Add([int]$n) }
        }
    }

    $m = $Summary.metrics
    $name = if ($m -and $m.PSObject.Properties['tenantDisplayName']) { $m.tenantDisplayName }
            elseif ($Summary.PSObject.Properties['tenantName']) { $Summary.tenantName } else { 'Source tenant' }
    $users = 0; $gb = 0.0
    if ($m -and $m.PSObject.Properties['licensedCount']) { $users = [int](ConvertTo-InvNum $m.licensedCount) }
    if ($m -and $m.PSObject.Properties['sharePointTotalGB']) { $gb = [math]::Ceiling((ConvertTo-InvNum $m.sharePointTotalGB)) }

    return [ordered]@{
        tenant           = [ordered]@{ name = "$name"; collectedAt = "$($Summary.collectedAt)" }
        concealedReports = [bool]($Evidence['_flags'].concealedReports)
        rows             = $rows
        fidSel           = @($fidSel)
        pricing          = [ordered]@{ users = $users; gb = [int]$gb }
    }
}

# ---------------------------------------------------------------- main

$sumPath = Join-Path $InventoryPath 'summary.json'
if (-not (Test-Path $sumPath)) { throw "summary.json not found in $InventoryPath" }
$summary = Get-Content -Raw $sumPath | ConvertFrom-Json
$map = Import-PowerShellDataFile (Join-Path $PSScriptRoot '..\tools\ToolMatch.WorkloadMap.psd1')
$evidence = Get-TenantEvidence -InventoryPath $InventoryPath
$tenantProfile = New-TenantProfile -Evidence $evidence -WorkloadMap $map -Summary $summary

[System.IO.File]::WriteAllText($ProfilePath,
    ($tenantProfile | ConvertTo-Json -Depth 6), [System.Text.UTF8Encoding]::new($false))
Write-Host "Wrote $ProfilePath"

& (Join-Path $PSScriptRoot '..\tools\New-SaaSComparisonHtml.ps1') -OutputPath $OutFile -TenantProfilePath $ProfilePath
Write-Host "Wrote $OutFile"
