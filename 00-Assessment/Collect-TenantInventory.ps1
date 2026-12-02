<#
.SYNOPSIS
    Collects a read-only inventory of a Microsoft 365 tenant ahead of a tenant-to-tenant migration.

.DESCRIPTION
    The script connects to Microsoft Graph, Exchange Online, SharePoint Online,
    Microsoft Teams and Purview (Security & Compliance) and collects a full inventory for
    estimating and planning a tenant-to-tenant migration with Microsoft Migration
    Orchestrator.

    The script is strictly read-only: it only issues GET requests against Microsoft Graph and
    read cmdlets (Get-/Resolve-) against the other services. No tenant configuration is changed.

    Output is written to .\Inventory_<TenantName>_<Role>_<timestamp>\ with CSV files under
    attachments\, a summary.json with key figures, and Collection.log.

.PARAMETER Role
    The tenant's role in the migration: Source (e.g. Contoso) or Target (e.g. Fabrikam).

.PARAMETER TenantName
    Short name for the tenant, used in the folder name and report. E.g. Contoso or Fabrikam.

.PARAMETER Customer
    Customer workspace name (letters, digits, '.', '_', '-'). Inventory output goes to
    customers\<Customer>\inventory\Inventory_<TenantName>_<Role>_<stamp> - either this
    or -OutputRoot is required for a new collection run.

.PARAMETER OutputRoot
    Root folder for output (explicit override). If omitted, -Customer must be given
    instead - all customer material lives under customers\<name>\, never in the repo.

.PARAMETER Sections
    Optional list of sections to collect. If omitted, all sections for the selected role run.
    Source role: Tenant, Licenses, Users, Groups, Roles, Security, Apps, AppSignIns, Exchange,
    Purview, OneDrive, SharePoint, Teams, Devices, Usage, Dns, PowerPlatform. PowerPlatform runs
    its own sign-in (Power Platform admin / Global admin; needs the
    Microsoft.PowerApps.Administration.PowerShell module - skipped with a reason if missing).

.PARAMETER SkipSections
    Optional list of sections to skip.

.PARAMETER SpoAdminUrl
    Optional override of the SharePoint admin URL. If not given it is derived from the tenant's
    initial *.onmicrosoft.com domain: https://<prefix>-admin.sharepoint.com.

.PARAMETER SourceInventoryPath
    Only with -Role Target: path to a previously collected source inventory folder. The script
    then compares source domains and users against target and writes DomainConflicts.csv and
    UserMatches.csv.

.PARAMETER SignInLookbackDays
    How far back the AppSignIns section looks in the Entra sign-in logs (1-30 days,
    default 30). Sign-in logs require Entra ID P1/P2 (30-day retention; Free keeps
    7 days) and one of the roles Reports Reader, Security Reader or Global Reader
    (permission AuditLog.Read.All - already requested). Without P1 the section
    falls back to the service principal sign-in activity report (beta, preview).
    https://learn.microsoft.com/en-us/graph/api/signin-list?view=graph-rest-beta
    https://learn.microsoft.com/en-us/graph/api/reportroot-list-serviceprincipalsigninactivities?view=graph-rest-beta

.PARAMETER SignInQueryThrottle
    Parallelism for the per-app sign-in log queries in AppSignIns (1-8, default 4).
    Uses ForEach-Object -Parallel - the Graph connection is reused across runspaces.
    Set 1 to force sequential queries.

.PARAMETER IncludeMicrosoftAppsInSignInLogs
    Also query the sign-in logs for Microsoft first-party apps. Default: they are
    skipped (status ReportOnly) - they exist in every tenant and need no action.

.PARAMETER TenantId
    Mandatory. Tenant ID (GUID) or a verified domain (e.g. contoso.com or
    contoso.onmicrosoft.com) of the tenant to collect from. Domains are resolved to a GUID
    via the tenant's openid-configuration (unauthenticated GET). The script aborts with an
    error if the connected tenant does not match -TenantId - collecting from the wrong tenant
    is impossible.

.EXAMPLE
    .\Collect-TenantInventory.ps1 -Role Source -TenantName Contoso -TenantId contoso.com -Customer contoso
    Collects a complete inventory from the Contoso tenant into
    customers\contoso\inventory\. When signing in with a B2B guest
    account (guest with an admin role in Contoso) the sign-in is directed into Contoso via
    -TenantId, and the script verifies the connected tenant really is Contoso before
    collecting data.

.PARAMETER DisableWAM
    Disables Web Account Manager (broker) for the Exchange Online, IPPS and Teams
    connections. Use if sign-in fails with a WAM/broker error.

.EXAMPLE
    .\Collect-TenantInventory.ps1 -Role Source -TenantName Contoso -TenantId contoso.com -Customer contoso
    Collects a complete inventory from the Contoso tenant (sign in as Global Admin for Contoso).

.EXAMPLE
    .\Collect-TenantInventory.ps1 -Role Target -TenantName Fabrikam -Customer contoso -SourceInventoryPath .\customers\contoso\inventory\Inventory_Contoso_Source_20261022_090302
    Collects the target inventory from Fabrikam and compares it with the Contoso inventory.

.EXAMPLE
    .\Collect-TenantInventory.ps1 -Role Source -TenantName Contoso -Customer contoso -Sections Exchange,Users -SkipSections Dns
    Runs only the Exchange and Users sections and skips DNS.

.NOTES
    Version: 1.0
    Requires: Microsoft.Graph.Authentication, ExchangeOnlineManagement,
            Microsoft.Online.SharePoint.PowerShell, MicrosoftTeams
#>
#requires -Version 7.2
[CmdletBinding(DefaultParameterSetName = 'Delegated')]
param(
    [Parameter(Mandatory)]
    [ValidateSet('Source','Target')]
    [string]$Role,

    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$TenantName,

    [ValidatePattern('^[A-Za-z0-9._-]+$')]
    [string]$Customer,

    [string]$OutputRoot,

    [string[]]$Sections,

    [string[]]$SkipSections,

    [string]$SpoAdminUrl,

    [string]$SourceInventoryPath,

    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$TenantId,

    [Parameter(DontShow)]
    [ValidateSet('Graph','Exchange','SharePoint','Teams','PowerPlatform')]
    [string]$ServiceGroup,

    [Parameter(DontShow)]
    [string]$OutputFolder,

    [switch]$DisableWAM,

    [switch]$UseDeviceCode,

    [switch]$NewWindow,

    [Parameter(DontShow)]
    [switch]$ChildPauseOnError,

    [ValidateRange(1,30)]
    [int]$SignInLookbackDays = 30,

    [ValidateRange(1,8)]
    [int]$SignInQueryThrottle = 4,

    [switch]$IncludeMicrosoftAppsInSignInLogs,

    # Collection depth: Basic skips per-object loops, Advanced is today's output,
    # Deep adds the heaviest collectors (none yet - reserved).
    [ValidateSet('Basic','Advanced','Deep')]
    [string]$Level = 'Advanced',

    # Certificate app-only auth (opt-in). Both must be given together; the
    # certificate must exist in Cert:\CurrentUser\My or Cert:\LocalMachine\My
    # with a private key. See docs/App-Only-Setup.md.
    [Parameter(ParameterSetName = 'AppOnly', Mandatory)]
    [ValidatePattern('^[0-9a-fA-F-]{36}$')]
    [string]$ClientId,

    [Parameter(ParameterSetName = 'AppOnly', Mandatory)]
    [ValidatePattern('^[0-9a-fA-F]{40}$')]
    [string]$CertificateThumbprint
)

Set-StrictMode -Version 1
$ErrorActionPreference = 'Stop'
# Invariant culture for output - otherwise Export-Csv writes decimals with a comma (da-DK),
# which gives wrong sums when the CSVs are read back.
[System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture

function Resolve-InventoryOutputRoot {
    # Pure: where a NEW inventory folder goes. Explicit -OutputRoot wins (unchanged
    # behaviour); else -Customer -> <repoRoot>\customers\<Customer>\inventory; else throw.
    param([string]$OutputRoot, [string]$Customer, [Parameter(Mandatory)][string]$RepoRoot)
    if ($OutputRoot) { return $OutputRoot }
    if ($Customer) { return (Join-Path $RepoRoot "customers\$Customer\inventory") }
    throw 'Pass -Customer <name> (output goes to customers/<name>/inventory) or -OutputRoot <path>.'
}

function Get-InventoryFolderName {
    # Pure: Inventory_<safe tenant>_<Role>_<stamp>. The tenant name is sanitised
    # only for the folder name - whitespace becomes '_' and path-illegal
    # characters are stripped. The original -TenantName still goes to
    # summary.json and the log.
    param(
        [Parameter(Mandatory)][string]$TenantName,
        [Parameter(Mandatory)][string]$Role,
        [Parameter(Mandatory)][string]$Timestamp
    )
    $safe = $TenantName -replace '\s+', '_'
    foreach ($c in [IO.Path]::GetInvalidFileNameChars()) { $safe = $safe.Replace([string]$c, '') }
    $safe = $safe.Trim('.', ' ')
    if (-not $safe) { $safe = 'tenant' }
    return "Inventory_${safe}_${Role}_${Timestamp}"
}

function Test-InventoryOutputPath {
    # Pure copy of Test-CustomerDataPath (tools/Common.psm1) - the collector stays
    # standalone and must not import the module. $true = outside the repo or under
    # customers/<name>/<something>; $false = anywhere else inside the repo.
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$RepoRoot)
    $sep  = [IO.Path]::DirectorySeparatorChar
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\', '/')
    $repo = [IO.Path]::GetFullPath($RepoRoot).TrimEnd('\', '/')
    if (-not $full.StartsWith("$repo$sep", 'OrdinalIgnoreCase')) {
        return (-not $full.Equals($repo, 'OrdinalIgnoreCase'))
    }
    $customers = Join-Path $repo 'customers'
    if (-not $full.StartsWith("$customers$sep", 'OrdinalIgnoreCase')) { return $false }
    $rest = $full.Substring($customers.Length).TrimStart('\', '/')
    return ($rest -match '[\\/]')
}

# Child processes get -Sections as one comma-separated string via -File
$Sections     = @($Sections     | ForEach-Object { "$_" -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$SkipSections = @($SkipSections | ForEach-Object { "$_" -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })

$script:ToolVersion = '1.0'
if ($ServiceGroup) {
    # Child process: reuses the existing inventory folder from the orchestrator
    $outDir    = $OutputFolder
    $attachDir = Join-Path $outDir 'attachments'
} elseif ($OutputFolder) {
    # Resume in an existing inventory folder (e.g. after an aborted run)
    if (-not (Test-Path $OutputFolder)) { throw "-OutputFolder not found: $OutputFolder" }
    $outDir      = (Resolve-Path $OutputFolder).Path
    $attachDir   = Join-Path $outDir 'attachments'
} else {
    $timestamp   = Get-Date -Format 'yyyyMMdd_HHmmss'
    $root        = Resolve-InventoryOutputRoot -OutputRoot $OutputRoot -Customer $Customer -RepoRoot (Split-Path $PSScriptRoot -Parent)
    $outDir      = Join-Path $root (Get-InventoryFolderName -TenantName $TenantName -Role $Role -Timestamp $timestamp)
    $attachDir   = Join-Path $outDir 'attachments'
}
if (-not (Test-InventoryOutputPath -Path $outDir -RepoRoot (Split-Path $PSScriptRoot -Parent))) {
    throw "Output would be written inside the repository outside customers/ - use customers/<name>/... (gitignored) or a path outside the repo: $outDir"
}
if (-not $ServiceGroup) { $null = New-Item -ItemType Directory -Path $attachDir -Force }
$logPath     = Join-Path $outDir 'Collection.log'

$script:Summary = [ordered]@{
    toolVersion     = $script:ToolVersion
    tenantName      = $TenantName
    role            = $Role
    collectedBy     = $null
    collectedAt     = (Get-Date).ToString('o')
    outputFolder    = $outDir
    metrics         = [ordered]@{}
    failedSections  = [ordered]@{}
    skippedSections = [ordered]@{}
    collectors      = @()
}
$script:ConcealedReports = $false
$script:AppOnly = [bool]$ClientId

# Certificate app-only: the cert must exist with a private key before any connect.
if ($script:AppOnly) {
    $script:ClientCertificate = @('Cert:\CurrentUser\My', 'Cert:\LocalMachine\My' | ForEach-Object {
        Get-Item (Join-Path $_ $CertificateThumbprint) -ErrorAction SilentlyContinue
    } | Where-Object { $_.HasPrivateKey } | Select-Object -First 1)
    if (-not $script:ClientCertificate) {
        throw "Certificate with thumbprint $CertificateThumbprint was not found or has no private key in Cert:\CurrentUser\My or Cert:\LocalMachine\My"
    }
}

# ---- Collector registry + status tracking (Phase 0) ---------------------------

$script:CollectorRegistry  = @{}
$script:CollectorRegistryAll = @()
$regFile = Join-Path $PSScriptRoot 'Collectors.psd1'
if (Test-Path $regFile) {
    try {
        $regData = Import-PowerShellDataFile $regFile
        # Collectors.Phase1.psd1: separate file - Import-PowerShellDataFile caps
        # a data file at 132 objects
        $phase1File = Join-Path $PSScriptRoot 'Collectors.Phase1.psd1'
        $regDataP1  = if (Test-Path $phase1File) { Import-PowerShellDataFile $phase1File } else { $null }
        $script:CollectorRegistryAll = @($regData.Collectors) + @($regDataP1.Collectors)
        foreach ($c in $script:CollectorRegistryAll) { $script:CollectorRegistry[$c.Name] = $c }
    } catch { Write-Warning "Collectors.psd1 could not be loaded: $($_.Exception.Message)" }
}
$script:CollectorRecords  = [System.Collections.Generic.List[object]]::new()
$script:CollectorWarnings = [System.Collections.Generic.List[string]]::new()
$script:CollectorRows     = 0
$script:CollectorStatusOverride = $null
$script:CollectorErrorOverride  = $null
$script:CollectorDepth          = 0
$script:CollectorNestedThrew    = $false
$script:CollectorNestedWarnRanges = [System.Collections.Generic.List[object]]::new()
$script:CollectorNestedSkips    = @{}

function Get-CollectorRegistryEntry {
    param([string]$Name)
    if ($script:CollectorRegistry.ContainsKey($Name)) { return $script:CollectorRegistry[$Name] }
    # Section-level calls: use the first registry entry of that section
    return @($script:CollectorRegistryAll | Where-Object { $_.Section -eq $Name -or ($_.Section -split ',') -contains $Name } | Select-Object -First 1)[0]
}

function Test-CollectorLevel {
    param([string]$Name)
    $rank = @{ Basic = 0; Advanced = 1; Deep = 2 }
    $reg = Get-CollectorRegistryEntry -Name $Name
    if (-not $reg -or -not $reg.Level) { return $true }
    return $rank[$reg.Level] -le $rank[$Level]
}

function Invoke-Collector {
    # Status wrapper around a collection block: measures duration, counts rows
    # written via Export-CsvSafe, classifies the outcome and records it in
    # $script:CollectorRecords (Collectors.<Group>.csv / summary.json.collectors).
    # On error it records and RETHROWS so the existing section try/catch still
    # sets failedSections - behaviour is unchanged.
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][scriptblock]$ScriptBlock
    )
    $reg = Get-CollectorRegistryEntry -Name $Name
    $rec = [ordered]@{
        TenantId         = $script:TenantGuid
        TenantName       = $TenantName
        CollectedAt      = (Get-Date).ToString('o')
        Collector        = $Name
        CollectorVersion = $script:ToolVersion
        Endpoint         = if ($reg -and $reg.Endpoint) { "$($reg.Endpoint)" } else { '' }
        Cmdlet           = if ($reg -and $reg.Cmdlet)   { "$($reg.Cmdlet)" }   else { '' }
        ApiVersion       = if ($reg) { "$($reg.ApiVersion)" } else { '' }
        ObjectCount      = 0
        DurationSeconds  = 0
        Status           = 'Unknown'
        Completeness     = 'Unknown'
        Errors           = ''
        Warnings         = ''
        KnownLimitations = if ($reg) { "$($reg.KnownLimitations)" } else { '' }
    }
    if ($reg -and "$($reg.Coverage)" -eq 'ManualDiscoveryRequired') {
        $rec.Status = 'ManualDiscoveryRequired'
        $script:CollectorRecords.Add([pscustomobject]$rec)
        return
    }
    if ($script:AppOnly -and $reg -and -not $reg.AppOnlySupported) {
        $rec.Status = 'NotSupported'
        $rec.Errors = 'Collector requires delegated authentication (AppOnlySupported=false in Collectors.psd1)'
        $script:CollectorRecords.Add([pscustomobject]$rec)
        return
    }
    if (-not (Test-CollectorLevel -Name $Name)) {
        $rec.Status = 'Skipped'
        $rec.Errors = "Below -Level $Level (collector level $($reg.Level))"
        $script:CollectorRecords.Add([pscustomobject]$rec)
        Write-Log "Collector '$Name' skipped: requires -Level $($reg.Level) or higher."
        return
    }
    # Never inherit an override left behind by a previous collector that threw
    $script:CollectorStatusOverride = $null
    $script:CollectorErrorOverride  = $null
    # Nested-attribution state (init defensively so the function also works when
    # loaded standalone in tests).
    if ($null -eq $script:CollectorDepth)           { $script:CollectorDepth = 0 }
    if ($null -eq $script:CollectorNestedWarnRanges){ $script:CollectorNestedWarnRanges = [System.Collections.Generic.List[object]]::new() }
    if ($null -eq $script:CollectorNestedSkips)     { $script:CollectorNestedSkips = @{} }

    $warnStart  = $script:CollectorWarnings.Count
    $skipBefore = @($script:Summary.skippedSections.Keys)
    $rowsBefore = $script:CollectorRows
    # Nesting: warnings and skippedSections produced while a NESTED collector
    # runs are attributed to that nested collector only. The outer status is
    # computed from its own warnings/skips - plus a nested throw -> PartialSuccess.
    $isNested        = $script:CollectorDepth -gt 0
    $nestedThrewIn   = $script:CollectorNestedThrew
    $nestedRangeIn   = @($script:CollectorNestedWarnRanges).Count
    $script:CollectorDepth++
    $nestedThrewOut  = $false
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        try {
            & $ScriptBlock
        } catch {
            $sw.Stop()
            $rec.DurationSeconds = [math]::Round($sw.Elapsed.TotalSeconds, 1)
            $msg = $_.Exception.Message
            $rec.Errors = $msg
            if (Test-GraphForbidden $_)                                     { $rec.Status = 'AccessDenied' }
            elseif ($msg -match 'Authentication needed|AADSTS|token|auth')  { $rec.Status = 'AuthenticationFailed' }
            else                                                            { $rec.Status = 'DiscoveryFailed' }
            $rec.Completeness = 'Unknown'
            $rec.Warnings = (@($script:CollectorWarnings | Select-Object -Skip $warnStart | Select-Object -First 3)) -join ' | '
            $script:CollectorRecords.Add([pscustomobject]$rec)
            if ($isNested) {
                # Attribute my consumed warnings/skips to me, and flag the throw
                # for the outer collector (outer -> PartialSuccess if it survives).
                $script:CollectorNestedThrew = $true
                $script:CollectorNestedWarnRanges.Add(@($warnStart, $script:CollectorWarnings.Count))
                foreach ($k in @($script:Summary.skippedSections.Keys | Where-Object { $skipBefore -notcontains $_ })) {
                    $script:CollectorNestedSkips[$k] = $true
                }
            }
            throw
        }
    } finally {
        $nestedThrewOut = $script:CollectorNestedThrew -and -not $nestedThrewIn
        # Consume the flag at the outermost level; while nested, propagate it
        # upward so the outermost collector also sees it.
        $script:CollectorNestedThrew = $nestedThrewIn -or ($nestedThrewOut -and $isNested)
        $script:CollectorDepth--
    }
    $sw.Stop()
    $rec.DurationSeconds = [math]::Round($sw.Elapsed.TotalSeconds, 1)
    $allNewSkips = @($script:Summary.skippedSections.Keys | Where-Object { $skipBefore -notcontains $_ })
    # Own skips = keys not already attributed to a deeper nested collector.
    $newSkips  = @($allNewSkips | Where-Object { -not $script:CollectorNestedSkips.ContainsKey($_) })
    # Own warnings = warnings in my window that are not inside a deeper nested
    # range.
    $nestedRanges = @($script:CollectorNestedWarnRanges | Select-Object -Skip $nestedRangeIn)
    $ownWarnIdx = for ($wi = $warnStart; $wi -lt $script:CollectorWarnings.Count; $wi++) {
        $insideNested = $false
        foreach ($rg in $nestedRanges) { if ($wi -ge $rg[0] -and $wi -lt $rg[1]) { $insideNested = $true; break } }
        if (-not $insideNested) { $wi }
    }
    $newWarns  = @($ownWarnIdx | ForEach-Object { "$($script:CollectorWarnings[$_])" } | Where-Object { $_.StartsWith('[WARN]') })
    # 'No data for X.csv' is informational - empty output alone is NotInUse,
    # not PartialSuccess.
    $statusWarns = @($newWarns | Where-Object { $_ -notmatch '^\[WARN\] No data for ' })
    # Attribute this (nested) collector's own warnings/skips so outer collectors
    # do not inherit them.
    if ($isNested) {
        $script:CollectorNestedWarnRanges.Add(@($warnStart, $script:CollectorWarnings.Count))
        foreach ($k in $newSkips) { $script:CollectorNestedSkips[$k] = $true }
    }
    $rec.Warnings    = (@($newWarns | Select-Object -First 3)) -join ' | '
    $rec.ObjectCount = $script:CollectorRows - $rowsBefore
    if ($script:CollectorStatusOverride) {
        # A block that completes but wants a specific outcome (e.g. every per-site
        # call denied -> AccessDenied, a cmdlet missing from the session) sets
        # $script:CollectorStatusOverride (+ optional CollectorErrorOverride)
        # instead of throwing.
        $rec.Status = "$script:CollectorStatusOverride"
        if ($script:CollectorErrorOverride) { $rec.Errors = "$script:CollectorErrorOverride" }
        $script:CollectorStatusOverride = $null
        $script:CollectorErrorOverride  = $null
    } elseif (@($newSkips | Where-Object { "$($script:Summary.skippedSections[$_])" -match 'no license' }).Count -gt 0) {
        $rec.Status = 'NotLicensed'
    } elseif ($newSkips.Count -gt 0) {
        $rec.Status = 'Skipped'
        if (-not $rec.Warnings) { $rec.Warnings = (@($newSkips | ForEach-Object { "${_}: $($script:Summary.skippedSections[$_])" }) | Select-Object -First 3) -join ' | ' }
    } elseif ($statusWarns.Count -gt 0 -or $nestedThrewOut) {
        # A nested collector that threw (and was caught by my block) or own
        # warnings -> PartialSuccess.
        $rec.Status = 'PartialSuccess'
    } elseif ($rec.ObjectCount -eq 0) {
        $rec.Status = 'NotInUse'
    } else {
        $rec.Status = 'Success'
    }
    $rec.Completeness = switch ($rec.Status) { 'Success' { 'Complete' } 'PartialSuccess' { 'Partial' } 'NotInUse' { 'Complete' } default { 'Unknown' } }
    $script:CollectorRecords.Add([pscustomobject]$rec)
}

function Write-Log {
    param([string]$Message, [ValidateSet('INFO','WARN','ERROR')][string]$Level = 'INFO')
    $line = "{0} [{1}] {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    $line | Out-File -FilePath $logPath -Append -Encoding utf8BOM
    if ($Level -ne 'INFO') { $script:CollectorWarnings.Add("[$Level] $Message") }
    switch ($Level) {
        'WARN'  { Write-Warning $Message }
        'ERROR' { Write-Host $line -ForegroundColor Red }
        default { Write-Host $line }
    }
}

function Export-CsvSafe {
    param([object[]]$Data, [string]$Name)
    $path = Join-Path $attachDir $Name
    if ($null -eq $Data -or $Data.Count -eq 0) {
        Write-Log "No data for $Name" -Level WARN
        return
    }
    $Data | Export-Csv -Path $path -NoTypeInformation -Encoding utf8BOM
    $script:CollectorRows += $Data.Count
    Write-Log "Wrote $($Data.Count) rows to attachments\$Name"
}

# ---------- Graph helpers ----------

function Get-GraphAll {
    # Fetches all pages from a Graph GET URI, with retry on 429/503 and @odata.nextLink following.
    param(
        [Parameter(Mandatory)][string]$Uri,
        [hashtable]$Headers,
        [int]$MaxRetries = 5
    )
    $results = [System.Collections.Generic.List[object]]::new()
    $next = $Uri
    while ($next) {
        $attempt = 0
        while ($true) {
            try {
                $params = @{ Method = 'GET'; Uri = $next; OutputType = 'PSObject' }
                if ($Headers) { $params['Headers'] = $Headers }
                $resp = Invoke-MgGraphRequest @params
                break
            }
            catch {
                $attempt++
                $status = $null
                if ($_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode }
                if (($status -eq 429 -or $status -eq 503) -and $attempt -le $MaxRetries) {
                    $retryAfter = 10
                    try {
                        $ra = $_.Exception.Response.Headers['Retry-After']
                        if ($ra) { $retryAfter = [int]($ra | Select-Object -First 1) }
                    } catch {}
                    Write-Log "Throttled ($status) on $next - waiting $retryAfter sec. (attempt $attempt/$MaxRetries)" -Level WARN
                    Start-Sleep -Seconds $retryAfter
                    continue
                }
                if (($status -eq 500 -or $status -eq 502 -or $status -eq 504) -and $attempt -le $MaxRetries) {
                    $retryAfter = [math]::Min(5 * [math]::Pow(2, $attempt - 1), 30)
                    Write-Log "Transient $status on $next - retrying in $retryAfter sec. (attempt $attempt/$MaxRetries)" -Level WARN
                    Start-Sleep -Seconds $retryAfter
                    continue
                }
                throw
            }
        }
        if ($null -eq $resp) { break }
        if ($resp.PSObject.Properties.Name -contains 'value') {
            foreach ($item in $resp.value) { $results.Add($item) }
            $nl = $resp.PSObject.Properties['@odata.nextLink']
            $next = if ($nl) { $nl.Value } else { $null }
        }
        else {
            $results.Add($resp)
            $next = $null
        }
    }
    return $results.ToArray()
}

function Invoke-GraphFirst {
    # One-request variant of Get-GraphAll: returns the first item of 'value' (or the
    # response itself when it is not paged). Same 429/503 retry. Errors are rethrown.
    # -Context names the caller in the throttle WARN (e.g. "Contoso CRM / nonInteractiveUser").
    param(
        [Parameter(Mandatory)][string]$Uri,
        [hashtable]$Headers,
        [int]$MaxRetries = 5,
        [string]$Context
    )
    $attempt = 0
    while ($true) {
        try {
            $params = @{ Method = 'GET'; Uri = $Uri; OutputType = 'PSObject' }
            if ($Headers) { $params['Headers'] = $Headers }
            $resp = Invoke-MgGraphRequest @params
            break
        }
        catch {
            $attempt++
            $status = $null
            if ($_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode }
            if (($status -eq 429 -or $status -eq 503) -and $attempt -le $MaxRetries) {
                $retryAfter = 10
                try {
                    $ra = $_.Exception.Response.Headers['Retry-After']
                    if ($ra) { $retryAfter = [int]($ra | Select-Object -First 1) }
                } catch {}
                $target = if ($Context) { $Context } else { $Uri }
                Write-Log "Throttled ($status) on $target - waiting $retryAfter sec. (attempt $attempt/$MaxRetries)" -Level WARN
                Start-Sleep -Seconds $retryAfter
                continue
            }
            if (($status -eq 500 -or $status -eq 502 -or $status -eq 504) -and $attempt -le $MaxRetries) {
                $target = if ($Context) { $Context } else { $Uri }
                $retryAfter = [math]::Min(5 * [math]::Pow(2, $attempt - 1), 30)
                Write-Log "Transient $status on $target - retrying in $retryAfter sec. (attempt $attempt/$MaxRetries)" -Level WARN
                Start-Sleep -Seconds $retryAfter
                continue
            }
            throw
        }
    }
    if ($null -eq $resp) { return $null }
    if ($resp.PSObject.Properties.Name -contains 'value') {
        return @($resp.value)[0]
    }
    return $resp
}

function Test-GraphForbidden {
    # True when a Graph error means "no access / no P1 licence" - distinct from other errors.
    param([Parameter(Mandatory)]$Err)
    $status = $null
    try { if ($Err.Exception.Response) { $status = [int]$Err.Exception.Response.StatusCode } } catch {}
    if ($status -eq 403) { return $true }
    return ("$($Err.Exception.Message)" -match '(?i)Authentication_RequestFromNonPremiumTenantOrB2CTenant|license')
}

function Get-AppSignInStatus {
    # Pure: status for one service principal.
    #   ActiveInWindow     - a sign-in log hit in the window, or report activity inside the window
    #   ActiveEarlier      - last activity (report) predates the window
    #   NoActivityRecorded - sources available, nothing found
    #   ReportOnly         - sign-in logs were not queried for this app (first-party
    #                        by default); only the activity report date is shown
    #   Unknown            - both sources unavailable
    param(
        [object[]]$LogDates,
        [object]$LastReportDate,
        [datetime]$WindowStart,
        [switch]$LogsUnavailable,
        [switch]$ReportUnavailable,
        [switch]$ReportOnly
    )
    if ($ReportOnly) { return 'ReportOnly' }
    if ($LogsUnavailable -and $ReportUnavailable) { return 'Unknown' }
    if (-not $LogsUnavailable -and $LogDates -and @($LogDates).Count -gt 0) { return 'ActiveInWindow' }
    if (-not $ReportUnavailable -and $LastReportDate) {
        if ([datetime]$LastReportDate -ge $WindowStart) { return 'ActiveInWindow' }
        return 'ActiveEarlier'
    }
    return 'NoActivityRecorded'
}

function Get-AppSignInQueryPlan {
    # Pure: which (appId, eventType) sign-in log queries to run.
    # The sign-in activity report is NOT used to filter: it is a beta preview and
    # has been observed to show months-old dates for apps in daily use. Every
    # non-Microsoft service principal is queried (managed identities only for the
    # 'managedIdentity' event type). Microsoft first-party apps are queried only
    # with -IncludeMicrosoftAppsInSignInLogs.
    param(
        [object[]]$ServicePrincipals,
        [switch]$IncludeMicrosoftApps
    )
    $plan = [System.Collections.Generic.List[object]]::new()
    foreach ($sp in $ServicePrincipals) {
        if ($sp.IsMicrosoftFirstParty -and -not $IncludeMicrosoftApps) { continue }
        $types = if ($sp.IsManagedIdentity) { @('managedIdentity') } else { @('interactiveUser','nonInteractiveUser','servicePrincipal') }
        foreach ($t in $types) { $plan.Add([pscustomobject]@{ AppId = $sp.appId; EventType = $t }) }
    }
    return $plan.ToArray()
}

function Get-AppSignInEta {
    # Pure: remaining-time estimate for the per-app sign-in log loop.
    # Average seconds per app so far x apps left; $null until at least 3 apps are done.
    param([int]$Done, [int]$Total, [timespan]$Elapsed)
    if ($Done -lt 3 -or $Done -ge $Total -or $Elapsed.TotalSeconds -le 0) { return $null }
    return [timespan]::FromSeconds($Elapsed.TotalSeconds / $Done * ($Total - $Done))
}

function Get-UpnDomain {
    # Pure: domain part of a UPN ('' when there is no @)
    param([AllowNull()][string]$Upn)
    if ("$Upn" -match '@([^@]+)$') { return $Matches[1] }
    return ''
}

function Get-DaysToExpiry {
    # Pure: whole days from now until EndDateTime ($null when no date)
    param([AllowNull()][object]$EndDateTime, [AllowNull()][object]$Now = (Get-Date))
    if (-not $EndDateTime) { return $null }
    return [int](([datetime]$EndDateTime) - $Now).TotalDays
}

function ConvertTo-AppCredentialRows {
    # Pure: one row per password/key credential on an app registration or service
    # principal. NEVER exports secretText / key material - metadata only.
    param(
        [Parameter(Mandatory)][object]$Owner,      # application or servicePrincipal object
        [Parameter(Mandatory)][ValidateSet('Application','ServicePrincipal')][string]$OwnerType
    )
    $rows = [System.Collections.Generic.List[object]]::new()
    $now = Get-Date
    foreach ($pc in @($Owner.passwordCredentials)) {
        $rows.Add([pscustomobject]@{
            OwnerType     = $OwnerType
            OwnerAppId    = "$($Owner.appId)"
            OwnerName     = "$($Owner.displayName)"
            CredentialType= 'Password'
            DisplayName   = "$($pc.displayName)"
            KeyId         = "$($pc.keyId)"
            StartDateTime = "$($pc.startDateTime)"
            EndDateTime   = "$($pc.endDateTime)"
            DaysToExpiry  = (Get-DaysToExpiry $pc.endDateTime $now)
        })
    }
    foreach ($kc in @($Owner.keyCredentials)) {
        $rows.Add([pscustomobject]@{
            OwnerType     = $OwnerType
            OwnerAppId    = "$($Owner.appId)"
            OwnerName     = "$($Owner.displayName)"
            CredentialType= 'Certificate'
            DisplayName   = "$($kc.displayName)"
            KeyId         = "$($kc.keyId)"
            StartDateTime = "$($kc.startDateTime)"
            EndDateTime   = "$($kc.endDateTime)"
            DaysToExpiry  = (Get-DaysToExpiry $kc.endDateTime $now)
        })
    }
    return $rows.ToArray()
}

function ConvertTo-SamlCertificateRows {
    # Pure: signing/verification certificates on SAML service principals -
    # metadata only (no key material).
    param([Parameter(Mandatory)][object[]]$ServicePrincipals)
    $rows = [System.Collections.Generic.List[object]]::new()
    $now = Get-Date
    foreach ($sp in $ServicePrincipals) {
        if ("$($sp.preferredSingleSignOnMode)" -ne 'saml') { continue }
        foreach ($kc in @($sp.keyCredentials | Where-Object { $_.usage -in 'Verify','Sign' })) {
            $rows.Add([pscustomobject]@{
                AppId         = "$($sp.appId)"
                DisplayName   = "$($sp.displayName)"
                Usage         = "$($kc.usage)"
                KeyId         = "$($kc.keyId)"
                Thumbprint    = "$($kc.customKeyIdentifier)"
                StartDateTime = "$($kc.startDateTime)"
                EndDateTime   = "$($kc.endDateTime)"
                DaysToExpiry  = (Get-DaysToExpiry $kc.endDateTime $now)
            })
        }
    }
    return $rows.ToArray()
}

function Get-SiteType {
    # Pure: site classification from template + SPO flags
    param(
        [AllowNull()][string]$Template,
        [AllowNull()][object]$IsTeamsConnected,
        [AllowNull()][object]$IsTeamsChannelConnected
    )
    if ("$Template" -match '^TEAMCHANNEL#0') { return 'PrivateChannel' }
    if ("$Template" -match '^TEAMCHANNEL#1') { return 'SharedChannel' }
    switch -Wildcard ("$Template") {
        'SITEPAGEPUBLISHING*' { return 'Communication' }
        'GROUP#0'             { return 'GroupConnected' }
        'TEAM#0'              { return 'Team' }
        'STS#*'               { if ($IsTeamsConnected) { return 'TeamsConnected' } return 'Team' }
        'SRCHCEN*'            { return 'SearchCenter' }
        'APPCATALOG*'         { return 'AppCatalog' }
        'PWA#0|PROJECTSITE*'  { return 'ProjectOnline' }
        default               { return 'Other' }
    }
}

function ConvertTo-ThirdPartyEvidence {
    # Pure: third-party mail/security vendor evidence. A row is emitted ONLY when
    # a concrete DNS record or connector field matches a known pattern - never a
    # guess. Generic external MX (not *.mail.protection.outlook.com) is flagged
    # as 'Other external MX'.
    param(
        [object[]]$DnsRows,            # Dns.csv rows (Domain, MX, SPF)
        [object[]]$OutboundConnectors, # EXO outbound connectors (Name, SmartHosts, SenderDomains)
        [object[]]$InboundConnectors,  # EXO inbound connectors (Name, SenderDomains)
        [object[]]$TransportRules      # names only (Name)
    )
    $patterns = @(
        @{ Vendor = 'Mimecast';        Rx = 'mimecast\.com' },
        @{ Vendor = 'Proofpoint';      Rx = 'pphosted\.com|ppe-hosted\.com' },
        @{ Vendor = 'Hornetsecurity';  Rx = 'hornetsecurity\.com' },
        @{ Vendor = 'Barracuda';       Rx = 'barracudanetworks\.com|ess\.barracuda' },
        @{ Vendor = 'CodeTwo';         Rx = 'codetwo\.' },
        @{ Vendor = 'Exclaimer';       Rx = 'exclaimer\.' },
        @{ Vendor = 'SpamTitan';       Rx = 'spamtitan' },
        @{ Vendor = 'Posti';           Rx = 'posti\.' }
    )
    $rows = [System.Collections.Generic.List[object]]::new()
    $matchVendor = { param([string]$Text) foreach ($p in $patterns) { if ($Text -match $p.Rx) { return $p.Vendor } } return $null }
    foreach ($d in @($DnsRows)) {
        foreach ($mx in @("$($d.MX)" -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
            $host_ = ($mx -replace '^\d+\s*', '').Trim()
            $v = & $matchVendor $host_
            if ($v) {
                $rows.Add([pscustomobject]@{ Vendor = $v; Domain = $d.Domain; Source = 'MX'; Evidence = $host_ })
            } elseif ($host_ -notmatch '(^|\.)mail\.protection\.outlook\.com$') {
                $rows.Add([pscustomobject]@{ Vendor = 'Other external MX'; Domain = $d.Domain; Source = 'MX'; Evidence = $host_ })
            }
        }
        foreach ($inc in @("$($d.SPF)" -split ' ' | Where-Object { $_ -match '^include:' } | ForEach-Object { $_ -replace '^include:', '' })) {
            $v = & $matchVendor $inc
            if ($v) { $rows.Add([pscustomobject]@{ Vendor = $v; Domain = $d.Domain; Source = 'SPF'; Evidence = $inc }) }
        }
    }
    foreach ($c in @($OutboundConnectors)) {
        foreach ($field in @(@($c.SmartHosts) + @($c.SenderDomains) + @($c.Name))) {
            $v = & $matchVendor "$field"
            if ($v) { $rows.Add([pscustomobject]@{ Vendor = $v; Domain = ''; Source = 'OutboundConnector'; Evidence = "$($c.Name): $field" }) }
        }
    }
    foreach ($c in @($InboundConnectors)) {
        foreach ($field in @(@($c.SenderDomains) + @($c.Name))) {
            $v = & $matchVendor "$field"
            if ($v) { $rows.Add([pscustomobject]@{ Vendor = $v; Domain = ''; Source = 'InboundConnector'; Evidence = "$($c.Name): $field" }) }
        }
    }
    foreach ($t in @($TransportRules)) {
        $v = & $matchVendor "$($t.Name)"
        if ($v) { $rows.Add([pscustomobject]@{ Vendor = $v; Domain = ''; Source = 'TransportRule'; Evidence = "$($t.Name)" }) }
    }
    return $rows.ToArray()
}

function ConvertTo-InboxRuleForwarding {
    # Pure: forwarding metadata from Get-InboxRule output. Rule bodies/conditions
    # are never emitted - only mailbox, rule name, forwarding kind and the TARGET
    # DOMAINS (never full addresses).
    param(
        [Parameter(Mandatory)][string]$Mailbox,
        [object[]]$Rules
    )
    $getDomains = {
        param($Addrs)
        @($Addrs | ForEach-Object { "$_" } | Where-Object { $_ } |
            ForEach-Object { if ($_ -match '@([A-Za-z0-9.-]+\.[A-Za-z]{2,})') { $Matches[1].ToLower() } elseif ($_ -match 'smtp:([^@]+@)?([A-Za-z0-9.-]+\.[A-Za-z]{2,})') { $Matches[2].ToLower() } }) |
            Sort-Object -Unique
    }
    $rows = foreach ($r in @($Rules)) {
        $domains = [System.Collections.Generic.List[string]]::new()
        $kinds   = [System.Collections.Generic.List[string]]::new()
        if ($r.ForwardTo)            { $kinds.Add('ForwardTo');            foreach ($d in @(& $getDomains $r.ForwardTo))            { $domains.Add($d) } }
        if ($r.ForwardAsAttachmentTo){ $kinds.Add('ForwardAsAttachmentTo');foreach ($d in @(& $getDomains $r.ForwardAsAttachmentTo)){ $domains.Add($d) } }
        if ($r.RedirectTo)           { $kinds.Add('RedirectTo');           foreach ($d in @(& $getDomains $r.RedirectTo))           { $domains.Add($d) } }
        if ($domains.Count -eq 0) { continue }
        [pscustomobject]@{
            Mailbox    = $Mailbox
            RuleName   = "$($r.Name)"
            Enabled    = "$($r.Enabled)"
            ForwardKind= ($kinds -join '; ')
            TargetDomains = (@($domains | Sort-Object -Unique) -join '; ')
        }
    }
    return $rows
}

function Merge-CollectorRecords {
    # Merges Collectors.<Group>.csv files written into the attachments folder
    # (tolerating the pre-Phase-1-fix location at the inventory root for resume
    # runs) with this process's own in-memory records. Keeps the latest record
    # per collector by CollectedAt - a resume re-run can produce several.
    param(
        [Parameter(Mandatory)][string]$AttachDir,
        [string]$LegacyDir,
        [object[]]$OwnRecords
    )
    $byName = [ordered]@{}
    $files = @()
    foreach ($dir in @($AttachDir, $LegacyDir) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -Unique) {
        $files += @(Get-ChildItem (Join-Path $dir 'Collectors.*.csv') -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -ne 'Collectors.csv' })
    }
    foreach ($cf in @($files | Sort-Object FullName -Unique)) {
        foreach ($row in @(Import-Csv -Path $cf.FullName)) {
            $cur = $byName[$row.Collector]
            if (-not $cur -or [datetime]$row.CollectedAt -gt [datetime]$cur.CollectedAt) { $byName[$row.Collector] = $row }
        }
    }
    foreach ($row in @($OwnRecords)) {
        $cur = $byName[$row.Collector]
        if (-not $cur -or [datetime]$row.CollectedAt -gt [datetime]$cur.CollectedAt) { $byName[$row.Collector] = $row }
    }
    return @($byName.Values)
}

function Test-ExoCmdlet {
    # Returns $true when the cmdlet exists in the connected Exchange session.
    # A missing cmdlet almost always means the management role holding it is not
    # assigned to the account (e.g. the Address Lists role is not in Organization
    # Management by default) - records AccessDenied + the role hint and returns
    # $false so the collector block can return early.
    # https://learn.microsoft.com/en-us/exchange/address-books/address-lists/address-lists
    param(
        [Parameter(Mandatory)][string]$Name,
        [string]$RoleHint
    )
    if (Get-Command $Name -ErrorAction SilentlyContinue) { return $true }
    $hint = if ($RoleHint) { " ($RoleHint)" } else { '' }
    $script:CollectorStatusOverride = 'AccessDenied'
    $script:Summary.skippedSections["Cmdlet:$Name"] = "$Name is not available in this Exchange session$hint - assign the management role to include this data"
    Write-Log "$Name is not available in this Exchange session$hint." -Level WARN
    return $false
}

function Get-DuplicateDisplayNames {
    # Pure: display names that appear more than once (case-insensitive).
    param([object[]]$DisplayNames)
    return @($DisplayNames | Where-Object { "$_" } | Group-Object |
        Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name } | Sort-Object)
}

function Get-ModuleLoadHint {
    # Returns a remediation hint when the error is the OneDrive files-on-demand
    # failure (0x8007016A 'The cloud file provider is not running') - module
    # files synced as cloud-only placeholders fail to load. $null otherwise.
    param([string]$Message)
    if ("$Message" -match '0x8007016A|cloud file provider') {
        return "The module files are OneDrive cloud-only placeholders - mark the module folder 'Always keep on this device' or reinstall with Install-Module <name> -Scope AllUsers"
    }
    return $null
}

function Test-PathUnderOneDrive {
    # Pure: $true when -Path sits under any of the given OneDrive roots
    # (typically $env:OneDrive, $env:OneDriveCommercial, $env:OneDriveConsumer).
    param(
        [Parameter(Mandatory)][string]$Path,
        [object[]]$OneDriveRoots
    )
    $p = $Path.TrimEnd('\','/')
    foreach ($r in @($OneDriveRoots)) {
        if (-not $r) { continue }
        $root = "$r".TrimEnd('\','/')
        if ($p.StartsWith($root + '\', [System.StringComparison]::OrdinalIgnoreCase) -or
            $p.StartsWith($root + '/', [System.StringComparison]::OrdinalIgnoreCase) -or
            $p.Equals($root, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

function Resolve-TeamsTenantId {
    # Pure-ish: resolves the connected Teams tenant GUID. Primary source is the
    # object returned by Connect-MicrosoftTeams (it exposes TenantId); falls back
    # to the -GetCsTenant scriptblock (Get-CsTenant). Returns $null when neither
    # source yields a tenant ID - the caller decides whether to reject.
    # https://learn.microsoft.com/en-us/powershell/module/teams/connect-microsoftteams
    param(
        $ConnectResult,
        [Parameter(Mandatory)][scriptblock]$GetCsTenant
    )
    $id = $null
    if ($null -ne $ConnectResult -and $ConnectResult.PSObject.Properties['TenantId']) {
        $id = "$($ConnectResult.TenantId)"
    }
    if (-not $id) {
        try {
            $csTenant = & $GetCsTenant
            if ($null -ne $csTenant -and $csTenant.PSObject.Properties['TenantId']) {
                $id = "$($csTenant.TenantId)"
            }
        } catch {
            Write-Log "Get-CsTenant failed while verifying the Teams tenant: $($_.Exception.Message)" -Level WARN
        }
    }
    if ($id) { return $id }
    return $null
}

function Get-GraphReport {
    # Fetches a Microsoft 365 usage report (CSV). Returns rows as objects.
    param(
        [Parameter(Mandatory)][string]$Endpoint,   # e.g. getEmailActivityUserDetail
        [string]$Period = 'D30',
        [string]$CsvName
    )
    $tmp = Join-Path $env:TEMP ("{0}_{1}.csv" -f $Endpoint, ([guid]::NewGuid().ToString('N')))
    try {
        $uri = if ($Period) { "https://graph.microsoft.com/v1.0/reports/${Endpoint}(period='$Period')" } else { "https://graph.microsoft.com/v1.0/reports/$Endpoint" }
        try {
            Invoke-MgGraphRequest -Method GET -Uri $uri -OutputFilePath $tmp
        }
        catch {
            # Fallback: some versions return the CSV content directly
            $resp = Invoke-MgGraphRequest -Method GET -Uri $uri
            if ($resp -is [string]) { $resp | Out-File -FilePath $tmp -Encoding utf8BOM }
            elseif ($resp) { ($resp | ConvertTo-Json -Depth 5) | Out-File -FilePath $tmp -Encoding utf8BOM }
        }
        if (-not (Test-Path $tmp) -or (Get-Item $tmp).Length -eq 0) { return @() }
        $rows = Import-Csv -Path $tmp
        if ($CsvName -and $rows) {
            Export-CsvSafe -Data $rows -Name $CsvName
            $upnCol = $rows[0].PSObject.Properties.Name | Where-Object { $_ -match 'User Principal Name' } | Select-Object -First 1
            if ($upnCol) {
                $sample = ($rows | Select-Object -First 5 | ForEach-Object { $_.$upnCol }) -join ' '
                if ($sample -match '\b[0-9A-F]{32,}\b' -and $sample -notmatch '@') {
                    $script:ConcealedReports = $true
                    Write-Log "Report $Endpoint appears to be anonymised (UPN shows hash values). Turn off 'Display concealed user, group, and site names' in the M365 admin center to get real names." -Level WARN
                }
            }
        }
        return $rows
    }
    finally {
        Remove-Item $tmp -Force -ErrorAction SilentlyContinue
    }
}

function Test-GraphSession {
    # True when a usable Microsoft Graph context exists in this process. The Graph
    # fallbacks can only run where Connect-MgGraph succeeded (the Graph child) -
    # the Exchange/SharePoint/Teams children deliberately have no Graph session.
    try { return ($null -ne (Get-MgContext)) } catch { return $false }
}

function ConvertTo-GB {
    param([object]$Value)
    if ($null -eq $Value -or "$Value" -eq '') { return 0 }
    $s = "$Value"
    if ($s -match '\(([\d,\.]+) bytes\)') { return [math]::Round([double]($Matches[1] -replace ',','') / 1GB, 2) }
    try { return [math]::Round([double]$s / 1GB, 2) } catch { return 0 }
}

function Resolve-TenantId {
    # Resolves a GUID or domain to the tenant GUID via openid-configuration (unauthenticated GET).
    param([Parameter(Mandatory)][string]$TenantIdOrDomain)
    if ($TenantIdOrDomain -match '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$') {
        return $TenantIdOrDomain.ToLower()
    }
    $url = "https://login.microsoftonline.com/$TenantIdOrDomain/v2.0/.well-known/openid-configuration"
    $cfg = Invoke-RestMethod -Method GET -Uri $url -ErrorAction Stop
    if ($cfg.issuer -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})') {
        return $Matches[1].ToLower()
    }
    throw "Could not derive tenant GUID from openid-configuration for '$TenantIdOrDomain' (issuer: $($cfg.issuer))"
}

$script:LicenseCaps = $null

function Test-LicenseGate {
    # Returns $false if the capability is known-absent (the section is skipped).
    # Unknown license status => collect anyway.
    param(
        [Parameter(Mandatory)][string]$Capability,
        [Parameter(Mandatory)][string]$Section,
        [Parameter(Mandatory)][string]$What
    )
    # $caps can be an (ordered) hashtable from Invoke-Licenses in the same process or a PSObject from a partial file
    $caps = $script:LicenseCaps
    if ($null -eq $caps -and $script:Summary.metrics.Contains('licenseCapabilities')) {
        $caps = $script:Summary.metrics['licenseCapabilities']
    }
    $known = $false; $value = $null
    if ($caps -is [System.Collections.IDictionary]) {
        if ($caps.Contains($Capability)) { $known = $true; $value = $caps[$Capability] }
    } elseif ($null -ne $caps -and $caps.PSObject.Properties[$Capability]) {
        $known = $true; $value = $caps.$Capability
    }
    if (-not $known) {
        Write-Log "License status for '$Capability' unknown - collecting $Section anyway."
        return $true
    }
    if (-not [bool]$value) {
        $reason = "Not collected: no license for $What in the tenant (servicePlan not found among active licenses)"
        $script:Summary.skippedSections[$Section] = $reason
        if (-not $script:Summary.metrics.Contains('licenseSkipped')) {
            $script:Summary.metrics.licenseSkipped = @()
        }
        $script:Summary.metrics.licenseSkipped = @($script:Summary.metrics.licenseSkipped) + $Section
        Write-Log "$Section skipped: no license for $What." -Level WARN
        return $false
    }
    return $true
}

function ConvertFrom-OneDriveUsageReport {
    # Maps rows from getOneDriveUsageAccountDetail (CSV) to the OneDrive.csv format.
    param([Parameter(Mandatory)][object[]]$Rows)
    $out = foreach ($r in $Rows) {
        $bytes = 0.0
        try { $bytes = [double]($r.'Storage Used (Byte)' -replace ',','') } catch {}
        [pscustomobject]@{
            Url                    = $r.'Site URL'
            Owner                  = $r.'Owner Principal Name'
            Title                  = $r.'Site Display Name'
            StorageUsageGB         = [math]::Round($bytes / 1GB, 2)
            StorageUsageMB         = [math]::Round($bytes / 1MB, 0)
            StorageQuotaGB         = $null
            LastContentModifiedDate= $r.'Last Activity Date'
            LockState              = ''
            SharingCapability      = ''
            Status                 = ''
            FileCount              = $r.'File Count'
            ActiveFileCount        = $r.'Active File Count'
            Source                 = 'Graph-fallback'
        }
    }
    return @($out)
}

function ConvertFrom-SharePointUsageReport {
    # Maps rows from getSharePointSiteUsageDetail (CSV) to the SharePointSites.csv format.
    param([Parameter(Mandatory)][object[]]$Rows)
    $out = foreach ($r in $Rows) {
        if ($r.'Is Deleted' -eq 'True') { continue }
        $bytes = 0.0
        try { $bytes = [double]($r.'Storage Used (Byte)' -replace ',','') } catch {}
        [pscustomobject]@{
            Url                     = $r.'Site URL'
            Owner                   = $r.'Owner Principal Name'
            Title                   = $r.'Owner Display Name'
            Template                = $r.'Root Web Template'
            SiteType                = Get-SiteType -Template $r.'Root Web Template' -IsTeamsConnected '' -IsTeamsChannelConnected ''
            HubSiteId               = ''
            SiteId                  = $r.'Site Id'
            StorageUsageGB          = [math]::Round($bytes / 1GB, 2)
            StorageQuotaGB          = $null
            LastContentModifiedDate = $r.'Last Activity Date'
            LockState               = ''
            SharingCapability       = ''
            GroupId                 = ''
            IsTeamsConnected        = ''
            IsTeamsChannelConnected = ''
            Status                  = ''
            FileCount               = $r.'File Count'
            ActiveFileCount         = $r.'Active File Count'
            Source                  = 'Graph-fallback'
        }
    }
    return @($out)
}

function Invoke-OneDriveFallback {
    Write-Log "OneDrive: using the Graph usage report as fallback (SPO admin not available)."
    $usage = Get-GraphReport -Endpoint 'getOneDriveUsageAccountDetail'
    if (-not $usage -or $usage.Count -eq 0) { throw "getOneDriveUsageAccountDetail returned no data" }
    $rows = ConvertFrom-OneDriveUsageReport -Rows $usage
    Export-CsvSafe -Data $rows -Name 'OneDrive.csv'
    # The raw report with all columns is also saved as an attachment
    Export-CsvSafe -Data $usage -Name 'OneDriveUsage.csv'
    $script:Summary.metrics.spoDataSource   = 'Graph-fallback'
    $script:Summary.metrics.fallbackUsed    = $true
    $script:Summary.metrics.oneDriveCount   = $rows.Count
    $script:Summary.metrics.oneDriveTotalGB = [math]::Round(($rows | Measure-Object StorageUsageGB -Sum).Sum, 2)
}

function Invoke-SharePointFallback {
    Write-Log "SharePoint: using Graph /sites/getAllSites + usage report as fallback (SPO admin not available)."
    $usageErr = $null
    $usage = $null
    try {
        $usage = Get-GraphReport -Endpoint 'getSharePointSiteUsageDetail'
    } catch {
        $usageErr = $_.Exception.Message
        Write-Log "getSharePointSiteUsageDetail failed: $usageErr" -Level WARN
    }
    $usageByUrl = @{}
    foreach ($u in @($usage)) {
        if ($u.'Site URL' -and $u.'Is Deleted' -ne 'True') { $usageByUrl[$u.'Site URL'.ToLower()] = $u }
    }

    $rows = [System.Collections.Generic.List[object]]::new()
    $sites = $null
    $sitesErr = $null
    try {
        $sites = Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/sites/getAllSites?$select=id,webUrl,displayName,createdDateTime,lastModifiedDateTime,isPersonalSite&$top=999'
    } catch {
        $sitesErr = $_.Exception.Message
        $hint = ''
        try { if ([int]$_.Exception.Response.StatusCode -eq 403) { $hint = ' (delegated /sites/getAllSites requires a SharePoint administrator role)' } } catch {}
        Write-Log "/sites/getAllSites failed: $sitesErr$hint" -Level WARN
    }
    if ($sites) {
        foreach ($s in ($sites | Where-Object { -not $_.isPersonalSite -and $_.webUrl -notmatch '-my\.sharepoint\.com/personal/' })) {
            $u = $usageByUrl[$s.webUrl.ToLower()]
            $bytes = 0.0
            if ($u) { try { $bytes = [double]($u.'Storage Used (Byte)' -replace ',','') } catch {} }
            $rows.Add([pscustomobject]@{
                Url                     = $s.webUrl
                Owner                   = if ($u) { $u.'Owner Principal Name' } else { '' }
                Title                   = $s.displayName
                Template                = if ($u) { $u.'Root Web Template' } else { '' }
                SiteType                = Get-SiteType -Template $(if ($u) { $u.'Root Web Template' } else { '' }) -IsTeamsConnected '' -IsTeamsChannelConnected ''
                HubSiteId               = ''
                SiteId                  = $s.id
                StorageUsageGB          = [math]::Round($bytes / 1GB, 2)
                StorageQuotaGB          = $null
                LastContentModifiedDate = if ($u) { $u.'Last Activity Date' } else { $s.lastModifiedDateTime }
                LockState               = ''
                SharingCapability       = ''
                GroupId                 = ''
                IsTeamsConnected        = ''
                IsTeamsChannelConnected = ''
                Status                  = ''
                FileCount               = if ($u) { $u.'File Count' } else { '' }
                ActiveFileCount         = if ($u) { $u.'Active File Count' } else { '' }
                CreatedDateTime         = $s.createdDateTime
                Source                  = 'Graph-fallback'
            })
            if ($u) { $usageByUrl.Remove($s.webUrl.ToLower()) }
        }
    }
    # Sites that only exist in the usage report (e.g. no access via /sites)
    foreach ($key in @($usageByUrl.Keys)) {
        $u = $usageByUrl[$key]
        foreach ($r in (ConvertFrom-SharePointUsageReport -Rows @($u))) { $rows.Add($r) }
    }
    if ($rows.Count -eq 0) {
        $why = @()
        if ($sitesErr) { $why += "getAllSites: $sitesErr" } else { $why += "getAllSites returned no sites" }
        if ($usageErr) { $why += "getSharePointSiteUsageDetail: $usageErr" } else { $why += "getSharePointSiteUsageDetail returned no rows" }
        throw ("SharePoint fallback returned no data - " + ($why -join '; '))
    }
    Export-CsvSafe -Data $rows.ToArray() -Name 'SharePointSites.csv'
    $script:Summary.metrics.spoDataSource       = 'Graph-fallback'
    $script:Summary.metrics.fallbackUsed        = $true
    $script:Summary.metrics.sharePointSiteCount = $rows.Count
    $script:Summary.metrics.sharePointTotalGB   = [math]::Round(($rows | Measure-Object StorageUsageGB -Sum).Sum, 2)
    $script:Summary.skippedSections['SharePointTenant'] = 'Requires SharePoint admin (not possible as a guest)'
    $script:Summary.skippedSections['ExternalUsers']    = 'Requires SharePoint admin (not possible as a guest)'
}

function Invoke-ExchangeFallback {
    # Fallback when Exchange Online PowerShell cannot be used (e.g. B2B guest).
    Write-Log "Exchange: using the Graph usage report as fallback (EXO PowerShell not available)."
    $usage = Get-GraphReport -Endpoint 'getMailboxUsageDetail'
    if (-not $usage -or $usage.Count -eq 0) { throw "getMailboxUsageDetail returned no data" }
    $rows = foreach ($r in $usage) {
        if ($r.'Is Deleted' -eq 'True') { continue }
        $bytes = 0.0
        try { $bytes = [double]($r.'Storage Used (Byte)' -replace ',','') } catch {}
        [pscustomobject]@{
            UserPrincipalName  = $r.'User Principal Name'
            DisplayName        = $r.'Display Name'
            RecipientTypeDetails = $r.'Recipient Type'
            TotalItemSizeGB    = [math]::Round($bytes / 1GB, 2)
            ItemCount          = $r.'Item Count'
            HasArchive         = $r.'Has Archive'
            LastUserActionTime = $r.'Last Activity Date'
            DeletedItemSizeGB  = $null
            Source             = 'Graph-fallback'
        }
    }
    Export-CsvSafe -Data @($rows) -Name 'MailboxStatistics.csv'
    # Limited Mailboxes.csv from the same report (only the columns the report provides)
    $mbxRows = foreach ($r in $rows) {
        [pscustomobject]@{
            UserPrincipalName  = $r.UserPrincipalName
            DisplayName        = $r.DisplayName
            RecipientTypeDetails = $r.RecipientTypeDetails
            PrimarySmtpAddress = ''
            TotalItemSizeGB    = $r.TotalItemSizeGB
            ArchiveStatus      = $r.HasArchive
            HasAnyHold         = ''
            HoldReasons        = ''
            ForwardingSmtpAddress = ''
            IsLarge50GB        = ($r.TotalItemSizeGB -gt 50)
            IsLarge100GB       = ($r.TotalItemSizeGB -gt 100)
            Source             = 'Graph-fallback'
        }
    }
    Export-CsvSafe -Data @($mbxRows) -Name 'Mailboxes.csv'
    $script:Summary.metrics.mailboxCount        = @($rows).Count
    $script:Summary.metrics.totalMailboxGB      = [math]::Round((@($rows) | Measure-Object TotalItemSizeGB -Sum).Sum, 2)
    $script:Summary.metrics.archiveMailboxCount = @($rows | Where-Object { $_.HasArchive -eq 'True' }).Count
    $script:Summary.metrics.mailboxesOver50GB   = @($mbxRows | Where-Object IsLarge50GB).Count
    $script:Summary.metrics.mailboxesOver100GB  = @($mbxRows | Where-Object IsLarge100GB).Count
    $script:Summary.metrics.holdsUnknown        = $true
    $script:Summary.metrics.fallbackUsed        = $true
    $script:Summary.skippedSections['MailboxHolds']      = 'Not available via Graph fallback (requires Exchange PowerShell)'
    $script:Summary.skippedSections['MailboxPermissions']= 'Not available via Graph fallback (requires Exchange PowerShell)'
    $script:Summary.skippedSections['Mailflow']          = 'Not available via Graph fallback (requires Exchange PowerShell)'
    Write-Log "Exchange fallback: holds, permissions, connectors, transport rules and forwarding are NOT covered (holdsUnknown=true)." -Level WARN
}

# ---------- Section definitions ----------

$script:SectionService = @{
    Tenant      = 'Graph'
    Licenses    = 'Graph'
    Users       = 'Graph'
    Groups      = 'Graph'
    Roles       = 'Graph'
    Security    = 'Graph'
    Apps        = 'Graph'
    Exchange    = 'EXO'
    Purview     = 'IPPS'
    OneDrive    = 'SPO'
    SharePoint  = 'SPO'
    Teams       = 'Graph+Teams'
    Devices     = 'Graph'
    Usage       = 'Graph'
    Dns         = 'None'
    CrossTenant = 'Graph+EXO'
    AppSignIns  = 'Graph'
}

$SourceSections = @('Tenant','Licenses','Users','Groups','Roles','Security','Apps','AppSignIns','Exchange','Purview','OneDrive','SharePoint','Teams','Devices','Usage','Dns','PowerPlatform')
$TargetSections = @('Tenant','Licenses','Users','Security','CrossTenant','TargetExchange')

# ---------- Source sections ----------

function Invoke-Tenant {
    $org = (Invoke-MgGraphRequest -OutputType PSObject -Method GET -Uri 'https://graph.microsoft.com/v1.0/organization').value | Select-Object -First 1
    $orgRow = [pscustomobject]@{
        Id                       = $org.id
        DisplayName              = $org.displayName
        CountryLetterCode        = $org.countryLetterCode
        CreatedDateTime          = $org.createdDateTime
        OnPremisesSyncEnabled    = [bool]$org.onPremisesSyncEnabled
        OnPremisesLastSyncDateTime = $org.onPremisesLastSyncDateTime
        VerifiedDomains          = ($org.verifiedDomains | Where-Object isVerified | ForEach-Object name) -join '; '
        InitialDomain            = ($org.verifiedDomains | Where-Object isInitial | ForEach-Object name) -join '; '
    }
    Export-CsvSafe -Data @($orgRow) -Name 'Organization.csv'

    $domains = Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/domains?$select=id,authenticationType,isDefault,isInitial,isVerified,supportedServices'
    $domRows = foreach ($d in $domains) {
        [pscustomobject]@{
            Id                 = $d.id
            AuthenticationType = $d.authenticationType
            IsDefault          = $d.isDefault
            IsInitial          = $d.isInitial
            IsVerified         = $d.isVerified
            SupportedServices  = ($d.supportedServices -join '; ')
        }
    }
    Export-CsvSafe -Data $domRows -Name 'Domains.csv'

    $script:Summary.metrics.tenantId               = $org.id
    $script:Summary.metrics.tenantDisplayName      = $org.displayName
    $script:Summary.metrics.hybridIdentity         = [bool]$org.onPremisesSyncEnabled
    $script:Summary.metrics.onPremisesLastSync     = $org.onPremisesLastSyncDateTime
    $script:Summary.metrics.domains                = @($domRows | Where-Object IsVerified | ForEach-Object Id)
    $script:Summary.metrics.verifiedDomainCount    = @($domRows | Where-Object IsVerified).Count
    $script:InitialDomain = ($org.verifiedDomains | Where-Object isInitial | Select-Object -First 1).name

    # Tenant config: authorization policy (guest invite / user consent settings)
    # https://learn.microsoft.com/en-us/graph/api/authorizationpolicy-get
    Invoke-Collector -Name 'AuthorizationPolicy' -ScriptBlock {
    try {
        $ap = Invoke-MgGraphRequest -OutputType PSObject -Method GET -Uri 'https://graph.microsoft.com/v1.0/policies/authorizationPolicy' -ErrorAction Stop
        $apRow = [pscustomobject]@{
            AllowInvitesFrom                        = "$($ap.allowInvitesFrom)"
            AllowedToSignUpEmailBasedSubscriptions  = "$($ap.allowedToSignUpEmailBasedSubscriptions)"
            AllowedToUseSSPR                        = "$($ap.allowedToUseSSPR)"
            AllowEmailVerifiedUsersToJoinOrganization = "$($ap.allowEmailVerifiedUsersToJoinOrganization)"
            AllowUserConsentForRiskyApps            = "$($ap.allowUserConsentForRiskyApps)"
            BlockMsolPowerShell                     = "$($ap.blockMsolPowerShell)"
            GuestUserRoleId                         = "$($ap.guestUserRoleId)"
            DefaultUserRoleAllowedToCreateApps      = "$($ap.defaultUserRolePermissions.allowedToCreateApps)"
            DefaultUserRoleAllowedToCreateSecurityGroups = "$($ap.defaultUserRolePermissions.allowedToCreateSecurityGroups)"
            DefaultUserRoleAllowedToCreateTenants   = "$($ap.defaultUserRolePermissions.allowedToCreateTenants)"
            DefaultUserRoleAllowedToReadOtherUsers  = "$($ap.defaultUserRolePermissions.allowedToReadOtherUsers)"
            PermissionGrantPolicyIdsAssignedToDefaultUserRole = (@($ap.defaultUserRolePermissions.permissionGrantPolicyIdsAssignedToDefaultUserRole) -join '; ')
        }
        Export-CsvSafe -Data @($apRow) -Name 'AuthorizationPolicy.csv'
    } catch {
        Write-Log "authorizationPolicy failed: $($_.Exception.Message)" -Level WARN
    }
    }

    # Admin consent request policy (admin consent workflow)
    # https://learn.microsoft.com/en-us/graph/api/adminconsentrequestpolicy-get
    Invoke-Collector -Name 'AdminConsentRequestPolicy' -ScriptBlock {
    try {
        $acp = Invoke-MgGraphRequest -OutputType PSObject -Method GET -Uri 'https://graph.microsoft.com/v1.0/policies/adminConsentRequestPolicy' -ErrorAction Stop
        $acpRow = [pscustomobject]@{
            IsEnabled          = "$($acp.isEnabled)"
            NotifyReviewers    = "$($acp.notifyReviewers)"
            RemindersEnabled   = "$($acp.remindersEnabled)"
            RequestDurationInDays = "$($acp.requestDurationInDays)"
            Reviewers          = (@($acp.reviewers | ForEach-Object { "$($_.query)" }) -join '; ')
            Version            = "$($acp.version)"
        }
        Export-CsvSafe -Data @($acpRow) -Name 'AdminConsentRequestPolicy.csv'
    } catch {
        if (Test-GraphForbidden $_) { throw }
        Write-Log "adminConsentRequestPolicy failed: $($_.Exception.Message)" -Level WARN
    }
    }

    # Administrative units (AdministrativeUnit.Read.All)
    # https://learn.microsoft.com/en-us/graph/api/administrativeunit-list
    Invoke-Collector -Name 'AdministrativeUnits' -ScriptBlock {
    $auRows = foreach ($au in @(Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/directory/administrativeUnits?$select=id,displayName,description,visibility,membershipType,membershipRule')) {
        $auCount = $null
        try { $auCount = [int](Invoke-MgGraphRequest -Method GET -Uri "https://graph.microsoft.com/v1.0/directory/administrativeUnits/$($au.id)/members/`$count" -Headers @{ ConsistencyLevel = 'eventual' } -ErrorAction Stop) } catch {}
        [pscustomobject]@{
            Id             = $au.id
            DisplayName    = $au.displayName
            Description    = $au.description
            Visibility     = "$($au.visibility)"
            MembershipType = "$($au.membershipType)"
            MembershipRule = $au.membershipRule
            MemberCount    = $auCount
        }
    }
    Export-CsvSafe -Data $auRows -Name 'AdministrativeUnits.csv'
    }

    # GDAP / partner relationships (DelegatedAdminRelationship.Read.All)
    # https://learn.microsoft.com/en-us/graph/api/tenantrelationship-list-delegatedadminrelationships
    Invoke-Collector -Name 'DelegatedAdminRelationships' -ScriptBlock {
    try {
        $gdap = @(Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/tenantRelationships/delegatedAdminRelationships')
        $gRows = foreach ($g in $gdap) {
            [pscustomobject]@{
                Id             = $g.id
                DisplayName    = $g.displayName
                CustomerTenantId = "$($g.customer.tenantId)"
                CustomerName   = "$($g.customer.displayName)"
                Status         = "$($g.status)"
                Duration       = "$($g.duration)"
                StartDateTime  = "$($g.createdDateTime)"
                EndDateTime    = "$($g.endDateTime)"
                Roles          = (@($g.accessDetails.unifiedRoles | ForEach-Object { $_.roleDefinitionId }) -join '; ')
            }
        }
        if ($gRows.Count -gt 0) { Export-CsvSafe -Data $gRows -Name 'DelegatedAdminRelationships.csv' }
        $script:Summary.metrics.gdapRelationshipCount = $gRows.Count
    } catch {
        if (Test-GraphForbidden $_) { throw }
        Write-Log "delegatedAdminRelationships failed: $($_.Exception.Message)" -Level WARN
    }
    }

    # Cross-tenant access settings (default + per-partner)
    # https://learn.microsoft.com/en-us/graph/api/crosstenantaccesspolicy-get
    # https://learn.microsoft.com/en-us/graph/api/crosstenantaccesspolicy-list-partners
    Invoke-Collector -Name 'CrossTenantAccessPolicy' -ScriptBlock {
    try {
        $xtp = Invoke-MgGraphRequest -OutputType PSObject -Method GET -Uri 'https://graph.microsoft.com/v1.0/policies/crossTenantAccessPolicy/default' -ErrorAction Stop
        $xtRow = [pscustomobject]@{
            Scope          = 'default'
            B2BCollabInbound  = "$($xtp.b2bCollaborationInbound.usersAndGroups.accessType)"
            B2BCollabOutbound = "$($xtp.b2bCollaborationOutbound.usersAndGroups.accessType)"
            B2BDirectInbound  = "$($xtp.b2bDirectConnectInbound.usersAndGroups.accessType)"
            B2BDirectOutbound = "$($xtp.b2bDirectConnectOutbound.usersAndGroups.accessType)"
            InboundTrustMfa   = "$($xtp.inboundTrust.mfaCompliantDevice)"
            InboundTrustCompliantDevice = "$($xtp.inboundTrust.compliantDevice)"
            InboundTrustHybridJoined    = "$($xtp.inboundTrust.hybridAzureADJoinedDevice)"
        }
        Export-CsvSafe -Data @($xtRow) -Name 'CrossTenantAccessPolicy.csv'
        # Per-partner settings (same shape as the target-side CrossTenant section)
        $partners = Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/policies/crossTenantAccessPolicy/partners'
        $pRows = @($partners | ForEach-Object {
            [pscustomobject]@{
                TenantId      = $_.tenantId
                B2bDirectConnectInbound = ($_.b2bDirectConnectInbound | ConvertTo-Json -Compress -Depth 5)
                B2bCollaborationInbound = ($_.b2bCollaborationInbound | ConvertTo-Json -Compress -Depth 5)
                InboundTrust  = ($_.inboundTrust | ConvertTo-Json -Compress -Depth 5)
            }
        })
        if ($pRows) { Export-CsvSafe -Data $pRows -Name 'CrossTenantPartners.csv' }
        $script:Summary.metrics.crossTenantPartnerCount = $pRows.Count
    } catch {
        if (Test-GraphForbidden $_) { throw }
        Write-Log "crossTenantAccessPolicy failed: $($_.Exception.Message)" -Level WARN
    }
    }
}

function Invoke-Licenses {
    $skus = Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/subscribedSkus'
    $rows = foreach ($s in $skus) {
        [pscustomobject]@{
            SkuId           = $s.skuId
            SkuPartNumber   = $s.skuPartNumber
            ConsumedUnits   = $s.consumedUnits
            EnabledUnits    = $s.prepaidUnits.enabled
            SuspendedUnits  = $s.prepaidUnits.suspended
            WarningUnits    = $s.prepaidUnits.warning
            AppliesTo       = $s.appliesTo
            CapabilityStatus= $s.capabilityStatus
        }
    }
    Export-CsvSafe -Data $rows -Name 'Licenses.csv'
    $script:Summary.metrics.licenses = @($rows | ForEach-Object { "$($_.SkuPartNumber) ($($_.ConsumedUnits)/$($_.EnabledUnits))" })

    # Service plan overview as an attachment
    $planRows = foreach ($s in $skus) {
        foreach ($p in @($s.servicePlans)) {
            [pscustomobject]@{
                SkuPartNumber      = $s.skuPartNumber
                ServicePlanName    = $p.servicePlanName
                ProvisioningStatus = "$($p.provisioningStatus)"
                AppliesTo          = $s.appliesTo
            }
        }
    }
    if ($planRows) { Export-CsvSafe -Data $planRows -Name 'LicenseServicePlans.csv' }

    # Derive license capabilities (only active SKUs with enabled units and active service plans)
    $capPatterns = [ordered]@{
        teamsPhone      = '^(MCOEV|MCOPSTN|MCOCAP)'
        intune          = '^INTUNE_A$'
        entraP1         = '^AAD_PREMIUM'
        entraP2         = '^AAD_PREMIUM_P2'
        exchangeArchive = '^(EXCHANGE_S_ARCHIVE|EXCHANGE_S_ENTERPRISE)$'
        purviewPremium  = '^(LOCKBOX_ENTERPRISE|EQUIVIO_ANALYTICS|INFO_GOVERNANCE|M365_ADVANCED_AUDITING)'
    }
    $caps  = [ordered]@{}
    $capSkus = [ordered]@{}
    foreach ($cap in $capPatterns.Keys) {
        $hits = [System.Collections.Generic.List[string]]::new()
        foreach ($s in $skus) {
            if ($s.capabilityStatus -ne 'Enabled' -or [int]$s.prepaidUnits.enabled -le 0) { continue }
            if (@($s.servicePlans | Where-Object { $_.servicePlanName -match $capPatterns[$cap] -and $_.provisioningStatus -ne 'Disabled' })) {
                $hits.Add($s.skuPartNumber)
            }
        }
        $caps[$cap]    = ($hits.Count -gt 0)
        $capSkus[$cap] = @($hits)
    }
    $script:LicenseCaps = $caps
    $script:Summary.metrics.licenseCapabilities  = $caps
    $script:Summary.metrics.licenseCapabilitySkus = $capSkus
    Write-Log ("Licens-capabilities: " + (($caps.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ', '))

    if ($Role -eq 'Target') {
        $mig = @($rows | Where-Object { $_.SkuPartNumber -match 'CROSS_TENANT|MIGRATION' })
        $script:Summary.metrics.migrationLicenseFound = ($mig.Count -gt 0)
        $script:Summary.metrics.migrationLicenses     = @($mig | ForEach-Object SkuPartNumber)
    }
}

function Invoke-Users {
    $baseProps = 'id,displayName,userPrincipalName,mail,proxyAddresses,userType,accountEnabled,onPremisesSyncEnabled,onPremisesImmutableId,usageLocation,createdDateTime,assignedLicenses,jobTitle,department,companyName,officeLocation,country'
    $signInAvailable = $true
    if (-not (Test-LicenseGate -Capability 'entraP1' -Section 'SignInActivity' -What 'sign-in activity (Entra ID P1)')) {
        $signInAvailable = $false
        $script:Summary.metrics.signInActivityUnavailable = $true
    }
    try {
        if ($signInAvailable) {
            $users = Get-GraphAll -Uri "https://graph.microsoft.com/v1.0/users?`$select=$baseProps,signInActivity&`$top=999"
        } else {
            $users = Get-GraphAll -Uri "https://graph.microsoft.com/v1.0/users?`$select=$baseProps&`$top=999"
        }
    }
    catch {
        if ($_.Exception.Message -match '403|Authorization_RequestDenied|premium|license') {
            Write-Log "signInActivity requires Entra ID P1 - fetching users without signInActivity." -Level WARN
            $signInAvailable = $false
            $script:Summary.metrics.signInActivityUnavailable = $true
            $users = Get-GraphAll -Uri "https://graph.microsoft.com/v1.0/users?`$select=$baseProps&`$top=999"
        } else { throw }
    }
    $skus = Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/subscribedSkus?$select=skuId,skuPartNumber'
    $skuMap = @{}; foreach ($s in $skus) { $skuMap[$s.skuId] = $s.skuPartNumber }
    $now = Get-Date
    $rows = foreach ($u in $users) {
        $lastSignIn = $u.signInActivity.lastSignInDateTime
        if (-not $lastSignIn) { $lastSignIn = $u.signInActivity.lastNonInteractiveSignInDateTime }
        $inactiveDays = $null
        if ($lastSignIn) { $inactiveDays = [int](($now - [datetime]$lastSignIn).TotalDays) }
        $lic = @($u.assignedLicenses | ForEach-Object { $skuMap[$_.skuId] } | Where-Object { $_ })
        [pscustomobject]@{
            Id                      = $u.id
            DisplayName             = $u.displayName
            UserPrincipalName       = $u.userPrincipalName
            Mail                    = $u.mail
            ProxyAddresses          = ($u.proxyAddresses -join '; ')
            UpnDomain               = (Get-UpnDomain $u.userPrincipalName)
            UserType                = $u.userType
            IsGuest                 = ($u.userType -eq 'Guest')
            AccountEnabled          = $u.accountEnabled
            OnPremisesSyncEnabled   = [bool]$u.onPremisesSyncEnabled
            HasOnPremisesImmutableId= [bool]$u.onPremisesImmutableId
            OnPremisesImmutableId   = "$($u.onPremisesImmutableId)"
            UsageLocation           = $u.usageLocation
            CreatedDateTime         = $u.createdDateTime
            AssignedLicenses        = ($lic -join '; ')
            IsLicensed              = ($lic.Count -gt 0)
            LastSignInDateTime      = $lastSignIn
            InactiveDays            = $inactiveDays
            IsInactive              = ($null -eq $inactiveDays -or $inactiveDays -gt 90)
            JobTitle                = $u.jobTitle
            Department              = $u.department
            CompanyName             = $u.companyName
            OfficeLocation          = $u.officeLocation
            Country                 = $u.country
        }
    }
    Export-CsvSafe -Data $rows -Name 'Users.csv'
    $members = @($rows | Where-Object UserType -eq 'Member')
    $script:Summary.metrics.userCount        = $rows.Count
    $script:Summary.metrics.memberCount      = $members.Count
    $script:Summary.metrics.guestCount       = @($rows | Where-Object IsGuest).Count
    $script:Summary.metrics.enabledUserCount = @($rows | Where-Object AccountEnabled).Count
    $script:Summary.metrics.disabledUserCount = @($rows | Where-Object { -not $_.AccountEnabled }).Count
    $script:Summary.metrics.licensedCount    = @($rows | Where-Object IsLicensed).Count
    $script:Summary.metrics.inactive90dCount = @($rows | Where-Object { $_.UserType -eq 'Member' -and $_.IsInactive }).Count
    $script:Summary.metrics.syncedUserCount  = @($rows | Where-Object OnPremisesSyncEnabled).Count
}

function Invoke-TargetUsers {
    $users = Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/users?$select=id,userPrincipalName,mail,proxyAddresses,displayName,userType,accountEnabled,onPremisesSyncEnabled&$top=999'
    $rows = foreach ($u in $users) {
        [pscustomobject]@{
            Id                    = $u.id
            UserPrincipalName     = $u.userPrincipalName
            Mail                  = $u.mail
            ProxyAddresses        = ($u.proxyAddresses -join '; ')
            DisplayName           = $u.displayName
            UserType              = $u.userType
            AccountEnabled        = $u.accountEnabled
            OnPremisesSyncEnabled = [bool]$u.onPremisesSyncEnabled
        }
    }
    Export-CsvSafe -Data $rows -Name 'Users.csv'
    $script:Summary.metrics.userCount = $rows.Count
}

function Invoke-Groups {
    $groups = Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/groups?$select=id,displayName,mail,mailEnabled,securityEnabled,groupTypes,membershipRule,onPremisesSyncEnabled,resourceProvisioningOptions,visibility,createdDateTime&$top=999'
    $rows = foreach ($g in $groups) {
        $memberCount = $null; $ownerCount = $null
        try {
            $c = Invoke-MgGraphRequest -Method GET -Uri "https://graph.microsoft.com/v1.0/groups/$($g.id)/transitiveMembers/`$count" -Headers @{ ConsistencyLevel = 'eventual' }
            $memberCount = [int]$c
        } catch {}
        try {
            $o = Invoke-MgGraphRequest -Method GET -Uri "https://graph.microsoft.com/v1.0/groups/$($g.id)/owners/`$count" -Headers @{ ConsistencyLevel = 'eventual' }
            $ownerCount = [int]$o
        } catch {}
        $type = 'Security'
        if (@($g.groupTypes) -contains 'Unified') { $type = 'Microsoft365' }
        elseif (@($g.groupTypes) | Where-Object { $_ -like 'DynamicMembership*' }) { $type = 'Dynamic' }
        elseif ($g.mailEnabled -and $g.securityEnabled) { $type = 'MailEnabledSecurity' }
        elseif ($g.mailEnabled -and -not $g.securityEnabled) { $type = 'Distribution' }
        [pscustomobject]@{
            Id                      = $g.id
            DisplayName             = $g.displayName
            Mail                    = $g.mail
            GroupType               = $type
            MailEnabled             = $g.mailEnabled
            SecurityEnabled         = $g.securityEnabled
            GroupTypes              = ($g.groupTypes -join '; ')
            MembershipRule          = $g.membershipRule
            OnPremisesSyncEnabled   = [bool]$g.onPremisesSyncEnabled
            IsTeam                  = (@($g.resourceProvisioningOptions) -contains 'Team')
            Visibility              = $g.visibility
            CreatedDateTime         = $g.createdDateTime
            MemberCount             = $memberCount
            OwnerCount              = $ownerCount
        }
    }
    Export-CsvSafe -Data $rows -Name 'Groups.csv'
    $script:Summary.metrics.groupCount       = $rows.Count
    $script:Summary.metrics.groupsByType     = @{}
    foreach ($t in ($rows | Group-Object GroupType)) { $script:Summary.metrics.groupsByType[$t.Name] = $t.Count }

    # Planner plans per Microsoft 365 group (Tasks.Read delegated)
    # https://learn.microsoft.com/en-us/graph/api/plannergroup-list-plans
    Invoke-Collector -Name 'PlannerPlans' -ScriptBlock {
    # Delegated Tasks.Read only returns plans for groups the signed-in user is a
    # member of - 403 per group is expected, so count and continue; one summary
    # WARN at the end. Full inventory needs app-only Tasks.Read.All.
    # https://learn.microsoft.com/en-us/graph/api/plannergroup-list-plans
    $m365Groups = @($rows | Where-Object { $_.GroupType -eq 'Microsoft365' })
    $planRows = [System.Collections.Generic.List[object]]::new()
    $gi = 0; $planDenied = 0; $planFailed = 0
    foreach ($g in $m365Groups) {
        $gi++
        if (($gi % 100) -eq 0) { Write-Log "  Planner plans: $gi/$($m365Groups.Count) groups" }
        try {
            foreach ($p in @(Get-GraphAll -Uri "https://graph.microsoft.com/v1.0/groups/$($g.Id)/planner/plans")) {
                $planRows.Add([pscustomobject]@{
                    GroupName       = $g.DisplayName
                    GroupId         = $g.Id
                    PlanTitle       = $p.title
                    PlanId          = $p.id
                    CreatedDateTime = $p.createdDateTime
                })
            }
        } catch {
            if (Test-GraphForbidden $_) { $planDenied++ } else { $planFailed++ }
        }
    }
    if ($planDenied -gt 0 -or $planFailed -gt 0) {
        Write-Log "Planner plans: $planDenied of $($m365Groups.Count) groups denied (the account is not a member - delegated Tasks.Read only covers member groups), $planFailed failed. Full inventory needs app-only Tasks.Read.All." -Level WARN
    }
    if ($m365Groups.Count -gt 0 -and $planDenied -ge $m365Groups.Count) {
        $script:CollectorStatusOverride = 'AccessDenied'
        $script:Summary.skippedSections['Planner'] = "Planner plans denied on all $($m365Groups.Count) groups - delegated Tasks.Read only covers member groups; full inventory needs app-only Tasks.Read.All"
    }
    if ($planRows.Count -gt 0) { Export-CsvSafe -Data $planRows.ToArray() -Name 'PlannerPlans.csv' }
    $script:Summary.metrics.plannerPlanCount = $planRows.Count
    }

    # Group details (Advanced): owner names, nested-group count, licences
    # https://learn.microsoft.com/en-us/graph/api/group-list-owners
    # https://learn.microsoft.com/en-us/graph/api/group-list-members
    # https://learn.microsoft.com/en-us/graph/api/group-list-assignedlicenses
    Invoke-Collector -Name 'GroupDetails' -ScriptBlock {
    $skuMap = @{}
    try { foreach ($s in @(Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/subscribedSkus?$select=skuId,skuPartNumber')) { $skuMap[$s.skuId] = $s.skuPartNumber } } catch {}
    $det = [System.Collections.Generic.List[object]]::new()
    $gi = 0
    foreach ($g in $rows) {
        $gi++
        if (($gi % 100) -eq 0) { Write-Log "  GroupDetails: $gi/$($rows.Count) groups" }
        $ownerUpns = @()
        try { $ownerUpns = @(Get-GraphAll -Uri "https://graph.microsoft.com/v1.0/groups/$($g.Id)/owners?`$select=userPrincipalName,displayName,mail&`$top=50" | ForEach-Object { if ($_.userPrincipalName) { $_.userPrincipalName } else { $_.displayName } }) } catch {}
        $nestedCount = $null
        try {
            $nestedCount = [int](Invoke-MgGraphRequest -Method GET -Uri "https://graph.microsoft.com/v1.0/groups/$($g.Id)/members/microsoft.graph.group/`$count" -Headers @{ ConsistencyLevel = 'eventual' } -ErrorAction Stop)
        } catch {}
        $licPart = @()
        try { $licPart = @(Get-GraphAll -Uri "https://graph.microsoft.com/v1.0/groups/$($g.Id)/assignedLicenses?`$select=skuId" | ForEach-Object { $skuMap[$_.skuId] } | Where-Object { $_ }) } catch {}
        $det.Add([pscustomobject]@{
            Id               = $g.Id
            DisplayName      = $g.DisplayName
            OwnerCount       = $ownerUpns.Count
            Owners           = ($ownerUpns -join '; ')
            MemberCount      = $g.MemberCount
            NestedGroupCount = $nestedCount
            MembershipRule   = $g.MembershipRule
            AssignedLicenses = ($licPart -join '; ')
        })
    }
    Export-CsvSafe -Data $det.ToArray() -Name 'GroupDetails.csv'
    }
}

function Invoke-Roles {
    $defs = @{}
    foreach ($d in (Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/roleManagement/directory/roleDefinitions?$select=id,displayName')) {
        $defs[$d.id] = $d.displayName
    }
    $assignments = Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/roleManagement/directory/roleAssignments?$expand=principal'
    $rows = foreach ($a in $assignments) {
        $p = $a.principal
        [pscustomobject]@{
            RoleName          = $defs[$a.roleDefinitionId]
            RoleDefinitionId  = $a.roleDefinitionId
            PrincipalId       = $a.principalId
            PrincipalType     = ($p.'@odata.type' -replace '#microsoft.graph.','')
            PrincipalName     = if ($p.displayName) { $p.displayName } else { $p.userPrincipalName }
            PrincipalUPN      = $p.userPrincipalName
            DirectoryScopeId  = $a.directoryScopeId
        }
    }
    Export-CsvSafe -Data $rows -Name 'AdminRoles.csv'
    $script:Summary.metrics.adminAssignmentCount = $rows.Count
    $script:Summary.metrics.globalAdminCount = @($rows | Where-Object { $_.RoleName -eq 'Global Administrator' }).Count
}

function Invoke-Security {
    $entraP1 = Test-LicenseGate -Capability 'entraP1' -Section 'EntraP1' -What 'Entra ID P1 (Conditional Access, sign-in activity, MFA registration)'
    # Conditional Access
    if (-not $entraP1) {
        $script:Summary.skippedSections['ConditionalAccess'] = "Not collected: no license for Entra ID P1 in the tenant (servicePlan AAD_PREMIUM not found among active licenses)"
    } else {
    try {
        $ca = Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/identity/conditionalAccess/policies'
        $caRows = foreach ($p in $ca) {
            [pscustomobject]@{
                Id            = $p.id
                DisplayName   = $p.displayName
                State         = $p.state
                CreatedDateTime = $p.createdDateTime
                ModifiedDateTime = $p.modifiedDateTime
                IncludeUsers    = ($p.conditions.users.includeUsers -join '; ')
                IncludeGroups   = ($p.conditions.users.includeGroups -join '; ')
                IncludeRoles    = ($p.conditions.users.includeRoles -join '; ')
                ExcludeUsers    = ($p.conditions.users.excludeUsers -join '; ')
                ExcludeGroups   = ($p.conditions.users.excludeGroups -join '; ')
                ExcludeRoles    = ($p.conditions.users.excludeRoles -join '; ')
                IncludeApplications = ($p.conditions.applications.includeApplications -join '; ')
                ClientAppTypes  = ($p.conditions.clientAppTypes -join '; ')
                IncludePlatforms = ($p.conditions.platforms.includePlatforms -join '; ')
                IncludeLocations = ($p.conditions.locations.includeLocations -join '; ')
                ExcludeLocations = ($p.conditions.locations.excludeLocations -join '; ')
                GrantOperator   = "$($p.grantControls.operator)"
                GrantControls   = ($p.grantControls.builtInControls -join '; ')
                AuthenticationStrength = "$($p.grantControls.authenticationStrength.displayName)"
                SessionControls = ($p.grantControls.sessionControls | ConvertTo-Json -Depth 4 -Compress)
                ConditionsJson  = ($p.conditions | ConvertTo-Json -Depth 6 -Compress)
            }
        }
        Export-CsvSafe -Data $caRows -Name 'ConditionalAccess.csv'
        $script:Summary.metrics.conditionalAccessCount = $caRows.Count
        $script:Summary.metrics.caEnabledCount = @($caRows | Where-Object State -eq 'enabled').Count
    } catch {
        Write-Log "Conditional Access could not be fetched (requires P1): $($_.Exception.Message)" -Level WARN
        $script:Summary.metrics.conditionalAccessCount = 0
    }
    }

    # Named locations (trusted IPs / countries used by Conditional Access)
    # https://learn.microsoft.com/en-us/graph/api/conditionalaccessroot-list-namedlocations
    try {
        $nl = Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/identity/conditionalAccess/namedLocations'
        $nlRows = foreach ($l in $nl) {
            $isIp = $l.'@odata.type' -match 'ipNamedLocation'
            [pscustomobject]@{
                Id                = $l.id
                DisplayName       = $l.displayName
                Type              = if ($isIp) { 'ip' } elseif ($l.'@odata.type' -match 'countryNamedLocation') { 'country' } else { "$($l.'@odata.type')" }
                IsTrusted         = [bool]$l.isTrusted
                IpRanges          = (($l.ipRanges | ForEach-Object cidrAddress) -join '; ')
                CountriesAndRegions = ($l.countriesAndRegions -join '; ')
                IncludeUnknownCountriesAndRegions = [bool]$l.includeUnknownCountriesAndRegions
                CreatedDateTime   = $l.createdDateTime
                ModifiedDateTime  = $l.modifiedDateTime
            }
        }
        Export-CsvSafe -Data $nlRows -Name 'NamedLocations.csv'
        $script:Summary.metrics.namedLocationCount = $nlRows.Count
        $script:Summary.metrics.trustedIpLocationCount = @($nlRows | Where-Object { $_.Type -eq 'ip' -and $_.IsTrusted }).Count
    } catch {
        Write-Log "Named locations could not be fetched: $($_.Exception.Message)" -Level WARN
        $script:Summary.metrics.namedLocationCount = 0
    }

    # Authentication methods policy (which methods the tenant allows / registration campaign)
    # https://learn.microsoft.com/en-us/graph/api/authenticationmethodspolicy-get
    try {
        $amp = Invoke-MgGraphRequest -OutputType PSObject -Method GET -Uri 'https://graph.microsoft.com/v1.0/policies/authenticationMethodsPolicy'
        $amRows = foreach ($c in @($amp.authenticationMethodConfigurations)) {
            [pscustomobject]@{
                Id            = $c.id
                MethodType    = "$($c.'@odata.type')" -replace '#microsoft\.graph\.', '' -replace 'AuthenticationMethodConfiguration$', ''
                State         = "$($c.state)"
                IncludeTargets = (@($c.includeTargets) | ForEach-Object { "$($_.id):$($_.targetType)" }) -join '; '
            }
        }
        if ($amp.registrationEnforcement) {
            $rc = $amp.registrationEnforcement.authenticationMethodsRegistrationCampaign
            $amRows += [pscustomobject]@{ Id = 'registrationCampaign'; MethodType = 'registrationCampaign'; State = "$($rc.state)"; IncludeTargets = ($rc.includeTargets | ForEach-Object { "$($_.id):$($_.targetType)" }) -join '; ' }
        }
        if ($amp.systemCredentialPreferences) {
            $amRows += [pscustomobject]@{ Id = 'systemCredentialPreferences'; MethodType = 'systemPreferredMfa'; State = "$($amp.systemCredentialPreferences.state)"; IncludeTargets = '' }
        }
        Export-CsvSafe -Data $amRows -Name 'AuthMethodsPolicy.csv'
        foreach ($k in 'microsoftAuthenticator','fido2','temporaryAccessPass','sms') {
            $hit = @($amRows | Where-Object { $_.MethodType -match $k } | Select-Object -First 1)
            $script:Summary.metrics["authMethod_$k"] = if ($hit) { $hit[0].State } else { 'unknown' }
        }
    } catch {
        Write-Log "Authentication methods policy could not be fetched: $($_.Exception.Message)" -Level WARN
    }

    # Security defaults
    try {
        $sd = Invoke-MgGraphRequest -OutputType PSObject -Method GET -Uri 'https://graph.microsoft.com/v1.0/policies/identitySecurityDefaultsEnforcementPolicy'
        $script:Summary.metrics.securityDefaultsEnabled = [bool]$sd.isEnabled
    } catch {
        $script:Summary.metrics.securityDefaultsEnabled = $null
    }

    # Authentication strengths (Policy.Read.All)
    # https://learn.microsoft.com/en-us/graph/api/authenticationstrengthpolicy-list
    Invoke-Collector -Name 'AuthStrengths' -ScriptBlock {
    try {
        $asRows = foreach ($p in @(Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/policies/authenticationStrengthPolicies?$select=id,displayName,description,policyType,requirementsSatisfied,allowedCombinations,createdDateTime')) {
            [pscustomobject]@{
                Id                   = $p.id
                DisplayName          = $p.displayName
                Description          = $p.description
                PolicyType           = "$($p.policyType)"
                RequirementsSatisfied= "$($p.requirementsSatisfied)"
                AllowedCombinations  = (@($p.allowedCombinations) -join '; ')
                CreatedDateTime      = $p.createdDateTime
            }
        }
        Export-CsvSafe -Data $asRows -Name 'AuthStrengths.csv'
    } catch {
        if (Test-GraphForbidden $_) { throw }
        Write-Log "authenticationStrengthPolicies failed: $($_.Exception.Message)" -Level WARN
    }
    }

    # Custom directory roles (isBuiltIn = false)
    # https://learn.microsoft.com/en-us/graph/api/unifiedroledefinition-list
    Invoke-Collector -Name 'CustomDirectoryRoles' -ScriptBlock {
    try {
        $crRows = foreach ($rdef in @(Get-GraphAll -Uri "https://graph.microsoft.com/v1.0/roleManagement/directory/roleDefinitions?`$filter=isBuiltIn eq false&`$select=id,displayName,description,isEnabled")) {
            [pscustomobject]@{
                Id          = $rdef.id
                DisplayName = $rdef.displayName
                Description = $rdef.description
                IsEnabled   = [bool]$rdef.isEnabled
            }
        }
        Export-CsvSafe -Data $crRows -Name 'CustomDirectoryRoles.csv'
        $script:Summary.metrics.customRoleCount = $crRows.Count
    } catch {
        if (Test-GraphForbidden $_) { throw }
        Write-Log "custom roleDefinitions failed: $($_.Exception.Message)" -Level WARN
    }
    }

    # Group settings + group lifecycle (expiration) policies
    # https://learn.microsoft.com/en-us/graph/api/groupsetting-list
    # https://learn.microsoft.com/en-us/graph/api/grouplifecyclepolicy-list
    Invoke-Collector -Name 'GroupSettings' -ScriptBlock {
    try {
        $gsRows = foreach ($gs in @(Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/groupSettings?$select=id,displayName,templateId,values')) {
            [pscustomobject]@{
                Id          = $gs.id
                DisplayName = $gs.displayName
                TemplateId  = $gs.templateId
                Values      = (@($gs.values | ForEach-Object { "$($_.name)=$($_.value)" }) -join '; ')
            }
        }
        Export-CsvSafe -Data $gsRows -Name 'GroupSettings.csv'
    } catch {
        if (Test-GraphForbidden $_) { throw }
        Write-Log "groupSettings failed: $($_.Exception.Message)" -Level WARN
    }
    }
    Invoke-Collector -Name 'GroupLifecyclePolicies' -ScriptBlock {
    try {
        $lpRows = foreach ($lp in @(Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/groupLifecyclePolicies')) {
            [pscustomobject]@{
                Id                          = $lp.id
                GroupLifetimeInDays         = $lp.groupLifetimeInDays
                ManagedGroupTypes           = "$($lp.managedGroupTypes)"
                AlternateNotificationEmails = "$($lp.alternateNotificationEmails)"
            }
        }
        Export-CsvSafe -Data $lpRows -Name 'GroupLifecyclePolicies.csv'
    } catch {
        if (Test-GraphForbidden $_) { throw }
        # 400 BadRequest: M365 group expiration needs an Entra P1+ license -
        # tenants without it get BadRequest, not an empty list.
        $lpStatus = $null
        if ($_.Exception.Response) { $lpStatus = [int]$_.Exception.Response.StatusCode }
        # Only call it NotLicensed when the licence map confirms no Entra ID P1
        $hasP1 = $null
        if ($script:LicenseCaps -is [System.Collections.IDictionary] -and $script:LicenseCaps.Contains('entraP1')) { $hasP1 = [bool]$script:LicenseCaps['entraP1'] }
        elseif ($null -ne $script:LicenseCaps -and $script:LicenseCaps.PSObject.Properties['entraP1']) { $hasP1 = [bool]$script:LicenseCaps.entraP1 }
        if ($lpStatus -eq 400 -and $hasP1 -eq $false) {
            $script:CollectorStatusOverride = 'NotLicensed'
            $script:Summary.skippedSections['GroupLifecyclePolicies'] = "groupLifecyclePolicies returned 400 - group expiration requires Entra ID P1 (no license in the tenant)"
        } elseif ($lpStatus -eq 400) {
            $script:CollectorStatusOverride = 'DiscoveryFailed'
            $script:CollectorErrorOverride  = "groupLifecyclePolicies returned 400 although Entra ID P1 is licensed: $($_.Exception.Message)"
        }
        Write-Log "groupLifecyclePolicies failed: $($_.Exception.Message)" -Level WARN
    }
    }

    # PIM eligible + active role assignments (needs Entra ID P2 -
    # https://learn.microsoft.com/en-us/graph/api/rolemanagement-directory-list-roleeligibilityschedules)
    Invoke-Collector -Name 'PimAssignments' -ScriptBlock {
    if (-not (Test-LicenseGate -Capability 'entraP2' -Section 'PIM' -What 'Entra ID P2 (PIM role schedules)')) { return }
    $schedSucceeded = 0; $schedDenied = 0
    foreach ($sched in @(
        @{ Name = 'PimEligibleAssignments'; Uri = 'https://graph.microsoft.com/v1.0/roleManagement/directory/roleEligibilitySchedules?$select=id,principalId,roleDefinitionId,directoryScopeId,scheduleInfo,memberType,status&$expand=principal($select=displayName,userPrincipalName),roleDefinition($select=displayName)'; Doc = 'https://learn.microsoft.com/en-us/graph/api/rolemanagement-directory-list-roleeligibilityschedules' },
        @{ Name = 'PimActiveAssignments';   Uri = 'https://graph.microsoft.com/v1.0/roleManagement/directory/roleAssignmentSchedules?$select=id,principalId,roleDefinitionId,directoryScopeId,scheduleInfo,memberType,status&$expand=principal($select=displayName,userPrincipalName),roleDefinition($select=displayName)';      Doc = 'https://learn.microsoft.com/en-us/graph/api/rolemanagement-directory-list-roleassignmentschedules' })) {
        try {
            $sRows = foreach ($asg in @(Get-GraphAll -Uri $sched.Uri)) {
                [pscustomobject]@{
                    Id               = $asg.id
                    Principal        = "$($asg.principal.userPrincipalName)"
                    PrincipalDisplayName = "$($asg.principal.displayName)"
                    PrincipalId      = $asg.principalId
                    Role             = "$($asg.roleDefinition.displayName)"
                    RoleDefinitionId = $asg.roleDefinitionId
                    DirectoryScopeId = "$($asg.directoryScopeId)"
                    MemberType       = "$($asg.memberType)"
                    Status           = "$($asg.status)"
                    StartDateTime    = "$($asg.scheduleInfo.startDateTime)"
                    EndDateTime      = "$($asg.scheduleInfo.expiration.endDateTime)"
                }
            }
            Export-CsvSafe -Data $sRows -Name "$($sched.Name).csv"
            $schedSucceeded++
        } catch {
            if (Test-GraphForbidden $_) {
                $denied = "$($sched.Name) denied (403): needs consent for RoleEligibilitySchedule.Read.Directory/RoleAssignmentSchedule.Read.Directory and a role such as Global Reader or Privileged Role Administrator"
                Write-Log $denied -Level WARN
                $script:CollectorStatusOverride = 'AccessDenied'
                $script:CollectorErrorOverride  = $denied
                $schedDenied++
            } else {
                Write-Log "$($sched.Name) failed: $($_.Exception.Message) ($($sched.Doc))" -Level WARN
            }
        }
    }
    if ($schedSucceeded -gt 0) {
        $script:Summary.metrics.pimUsed = $true
        if ($schedDenied -gt 0) { $script:CollectorStatusOverride = 'PartialSuccess' }
    }
    }

    # MFA registration
    Invoke-Collector -Name 'MfaRegistration' -ScriptBlock {
    if (-not $entraP1) {
        $script:Summary.skippedSections['MfaRegistration'] = "Not collected: no license for Entra ID P1 in the tenant (servicePlan AAD_PREMIUM not found among active licenses)"
        return
    }
    try {
        $mfa = @(Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/reports/authenticationMethods/userRegistrationDetails?$top=999')
    } catch {
        if (Test-GraphForbidden $_) {
            $denied = "MfaRegistration denied (403): needs AuditLog.Read.All consent and a role such as Reports Reader, Security Reader or Global Reader"
            Write-Log $denied -Level WARN
            $script:CollectorStatusOverride = 'AccessDenied'
            $script:CollectorErrorOverride  = $denied
        } else {
            Write-Log "MfaRegistration failed: $($_.Exception.Message)" -Level WARN
            $script:CollectorStatusOverride = 'DiscoveryFailed'
            $script:CollectorErrorOverride  = $_.Exception.Message
        }
        return
    }
    $mfaRows = foreach ($m in $mfa) {
        [pscustomobject]@{
            Id                = $m.id
            UserPrincipalName = $m.userPrincipalName
            UserDisplayName   = $m.userDisplayName
            UserType          = $m.userType
            IsAdmin           = $m.isAdmin
            IsMfaRegistered   = $m.isMfaRegistered
            IsMfaCapable      = $m.isMfaCapable
            IsSsprRegistered  = $m.isSsprRegistered
            MethodsRegistered = ($m.methodsRegistered -join '; ')
        }
    }
    Export-CsvSafe -Data $mfaRows -Name 'MfaRegistration.csv'
    $script:Summary.metrics.mfaRegisteredCount = @($mfaRows | Where-Object IsMfaRegistered).Count
    $script:Summary.metrics.mfaTotalCount      = @($mfaRows).Count
    }
}

$script:MicrosoftTenantId = 'f8cdef31-a31e-4b4a-93e4-5f571e91255a'

# Permissions that grant broad or complete access - flagged in AppPermissions.csv
# so the readiness report can point them out (they must be re-consented in the target).
$script:HighPrivilegePermissionPatterns = @(
    '*.ReadWrite.All', 'Mail.*', 'Files.*.All', 'Sites.*.All', 'Directory.*',
    'RoleManagement.*', 'full_access_as_app', 'Application.ReadWrite.All')

function Test-HighPrivilegePermission {
    param([string]$Permission)
    if (-not $Permission) { return $false }
    foreach ($pat in $script:HighPrivilegePermissionPatterns) {
        if ($Permission -like $pat) { return $true }
    }
    return $false
}

function ConvertTo-AppPermissionSummaryRows {
    # Pure: granted API permissions, ONE ROW PER enterprise app + resource.
    # - ApplicationPermissions: from servicePrincipal/{id}/appRoleAssignments,
    #   resolved via ResourceServicePrincipals ('(member)' for the zero role id,
    #   the GUID for unresolvable ids - also listed in UnresolvedPermissions).
    # - DelegatedPermissionsAdminConsent / DelegatedPermissionsUserConsent:
    #   distinct scope tokens from AllPrincipals / Principal grants.
    # - UserConsentCount: distinct principalIds with Principal grants for the
    #   app+resource pair (never the IDs themselves).
    param(
        [object[]]$ClientServicePrincipals,
        [hashtable]$RoleAssignmentsByClientId,
        [object[]]$PermissionGrants,
        [hashtable]$ResourceServicePrincipals
    )
    $zeroId = '00000000-0000-0000-0000-000000000000'
    $rows = [System.Collections.Generic.List[object]]::new()
    foreach ($sp in $ClientServicePrincipals) {
        # Application permissions per resource
        $appPermsByRes = [ordered]@{}
        $unresolvedByRes = @{}
        foreach ($a in @($RoleAssignmentsByClientId["$($sp.id)"])) {
            $rid = "$($a.resourceId)"
            $res = $ResourceServicePrincipals[$rid]
            if (-not $appPermsByRes.Contains($rid)) { $appPermsByRes[$rid] = [System.Collections.Generic.List[string]]::new() }
            if ("$($a.appRoleId)" -eq $zeroId) {
                $appPermsByRes[$rid].Add('(member)')
            } elseif ($res -and $res.Roles.Contains("$($a.appRoleId)")) {
                $appPermsByRes[$rid].Add($res.Roles["$($a.appRoleId)"])
            } else {
                $appPermsByRes[$rid].Add("$($a.appRoleId)")
                if (-not $unresolvedByRes.Contains($rid)) { $unresolvedByRes[$rid] = [System.Collections.Generic.List[string]]::new() }
                $unresolvedByRes[$rid].Add("$($a.appRoleId)")
            }
        }
        # Delegated grants per resource, split by consent type
        $adminScopesByRes = @{}; $userScopesByRes = @{}; $principalsByRes = @{}
        foreach ($g in @($PermissionGrants | Where-Object { "$($_.clientId)" -eq "$($sp.id)" })) {
            $rid = "$($g.resourceId)"
            $tokens = @("$($g.scope)" -split '\s+' | Where-Object { $_ })
            if ("$($g.consentType)" -eq 'AllPrincipals') {
                if (-not $adminScopesByRes.Contains($rid)) { $adminScopesByRes[$rid] = [System.Collections.Generic.List[string]]::new() }
                foreach ($t in $tokens) { $adminScopesByRes[$rid].Add($t) }
            } else {
                if (-not $userScopesByRes.Contains($rid)) { $userScopesByRes[$rid] = [System.Collections.Generic.List[string]]::new() }
                foreach ($t in $tokens) { $userScopesByRes[$rid].Add($t) }
                if (-not $principalsByRes.Contains($rid)) { $principalsByRes[$rid] = @{} }
                if ("$($g.principalId)") { $principalsByRes[$rid]["$($g.principalId)"] = $true }
            }
        }
        foreach ($rid in @($appPermsByRes.Keys + $adminScopesByRes.Keys + $userScopesByRes.Keys | Sort-Object -Unique)) {
            $res   = $ResourceServicePrincipals[$rid]
            $appP  = @($appPermsByRes[$rid] | Sort-Object -Unique)
            $admP  = @($adminScopesByRes[$rid] | Sort-Object -Unique)
            $usrP  = @($userScopesByRes[$rid] | Sort-Object -Unique)
            $rows.Add([pscustomobject]@{
                ClientDisplayName                 = $sp.displayName
                ClientAppId                       = $sp.appId
                ClientServicePrincipalId          = $sp.id
                Resource                          = if ($res) { $res.DisplayName } else { '' }
                ResourceServicePrincipalId        = $rid
                ApplicationPermissions            = ($appP -join '; ')
                DelegatedPermissionsAdminConsent  = ($admP -join '; ')
                DelegatedPermissionsUserConsent   = ($usrP -join '; ')
                UserConsentCount                  = @($principalsByRes[$rid].Keys).Count
                HighPrivilegeApplication          = (@($appP | Where-Object { Test-HighPrivilegePermission -Permission $_ }) -join '; ')
                HighPrivilegeDelegated            = (@(@($admP) + @($usrP) | Sort-Object -Unique | Where-Object { Test-HighPrivilegePermission -Permission $_ }) -join '; ')
                UnresolvedPermissions             = (@($unresolvedByRes[$rid] | Sort-Object -Unique) -join '; ')
            })
        }
    }
    return $rows
}

function Resolve-GraphUsersById {
    # Resolves principalIds to users in bulk via POST directoryObjects/getByIds
    # (max 1000 ids per call, Directory.Read.All). Returns id -> @{UPN;DisplayName}.
    # https://learn.microsoft.com/en-us/graph/api/directoryobject-getbyids
    param([object[]]$PrincipalIds)
    $userMap = @{}
    $ids = @($PrincipalIds | Where-Object { "$_" } | ForEach-Object { "$_" } | Sort-Object -Unique)
    for ($ci = 0; $ci -lt $ids.Count; $ci += 1000) {
        $chunk = @($ids[$ci..([math]::Min($ci + 999, $ids.Count - 1))])
        try {
            $resp = Invoke-MgGraphRequest -Method POST -Uri 'https://graph.microsoft.com/v1.0/directoryObjects/getByIds' `
                -Body (@{ ids = $chunk; types = @('user') } | ConvertTo-Json) -ContentType 'application/json' `
                -OutputType PSObject -ErrorAction Stop
            foreach ($u in @($resp.value)) {
                $userMap["$($u.id)"] = @{ UserPrincipalName = "$($u.userPrincipalName)"; DisplayName = "$($u.displayName)" }
            }
        } catch {
            if (Test-GraphForbidden $_) { throw }
            Write-Log "directoryObjects/getByIds chunk at $ci failed: $($_.Exception.Message)" -Level WARN
        }
    }
    return $userMap
}

function ConvertTo-AppDelegatedUserRows {
    # Pure: ONE ROW PER enterprise app + resource + consenting user (Principal
    # grants only; scopes from all that user's grants for the pair merged),
    # plus one 'All users (admin consent)' row per app+resource with
    # AllPrincipals grants - so the file answers "who has what" completely.
    # UsersById: principalId -> @{ UserPrincipalName; DisplayName }; unresolved
    # ids get '(deleted or unresolved user)'.
    param(
        [object[]]$ClientServicePrincipals,
        [object[]]$PermissionGrants,
        [hashtable]$ResourceServicePrincipals,
        [hashtable]$UsersById
    )
    $rows = [System.Collections.Generic.List[object]]::new()
    foreach ($sp in $ClientServicePrincipals) {
        $adminByRes = @{}; $userByRes = @{}
        foreach ($g in @($PermissionGrants | Where-Object { "$($_.clientId)" -eq "$($sp.id)" })) {
            $rid = "$($g.resourceId)"
            $tokens = @("$($g.scope)" -split '\s+' | Where-Object { $_ })
            if ("$($g.consentType)" -eq 'AllPrincipals') {
                if (-not $adminByRes.Contains($rid)) { $adminByRes[$rid] = [System.Collections.Generic.List[string]]::new() }
                foreach ($t in $tokens) { $adminByRes[$rid].Add($t) }
            } else {
                $pid2 = "$($g.principalId)"
                if (-not $pid2) { continue }
                if (-not $userByRes.Contains($rid)) { $userByRes[$rid] = @{} }
                if (-not $userByRes[$rid].Contains($pid2)) { $userByRes[$rid][$pid2] = [System.Collections.Generic.List[string]]::new() }
                foreach ($t in $tokens) { $userByRes[$rid][$pid2].Add($t) }
            }
        }
        foreach ($rid in @($adminByRes.Keys + $userByRes.Keys | Sort-Object -Unique)) {
            $res = $ResourceServicePrincipals[$rid]
            $base = @{
                ClientDisplayName          = $sp.displayName
                ClientAppId                = $sp.appId
                ClientServicePrincipalId   = $sp.id
                Resource                   = if ($res) { $res.DisplayName } else { '' }
                ResourceServicePrincipalId = $rid
            }
            if ($adminByRes.Contains($rid)) {
                $admP = @($adminByRes[$rid] | Sort-Object -Unique)
                $rows.Add([pscustomobject]($base + @{
                    UserPrincipalName     = 'All users (admin consent)'
                    UserDisplayName       = ''
                    UserId                = ''
                    DelegatedPermissions  = ($admP -join '; ')
                    HighPrivilegeDelegated= (@($admP | Where-Object { Test-HighPrivilegePermission -Permission $_ }) -join '; ')
                }))
            }
            if ($userByRes.Contains($rid)) {
                foreach ($pid2 in @($userByRes[$rid].Keys | Sort-Object)) {
                    $u   = $UsersById[$pid2]
                    $usrP = @($userByRes[$rid][$pid2] | Sort-Object -Unique)
                    $rows.Add([pscustomobject]($base + @{
                        UserPrincipalName     = if ($u -and $u.UserPrincipalName) { $u.UserPrincipalName } else { '(deleted or unresolved user)' }
                        UserDisplayName       = if ($u) { "$($u.DisplayName)" } else { '' }
                        UserId                = $pid2
                        DelegatedPermissions  = ($usrP -join '; ')
                        HighPrivilegeDelegated= (@($usrP | Where-Object { Test-HighPrivilegePermission -Permission $_ }) -join '; ')
                    }))
                }
            }
        }
    }
    return $rows
}

function ConvertTo-AppRegistrationPermissionRows {
    # Pure: requested (not necessarily granted) permissions from app
    # registration requiredResourceAccess. Type 'Role' = Application,
    # 'Scope' = Delegated. Resource/permission names resolved via
    # ResourceByAppId (appId -> @{ DisplayName; Roles=@{id=value}; Scopes=@{id=value} }).
    param(
        [object[]]$Applications,
        [hashtable]$ResourceByAppId
    )
    $rows = [System.Collections.Generic.List[object]]::new()
    foreach ($a in $Applications) {
        foreach ($rra in @($a.requiredResourceAccess)) {
            $res = $ResourceByAppId["$($rra.resourceAppId)"]
            foreach ($ra in @($rra.resourceAccess)) {
                $ptype    = if ("$($ra.type)" -eq 'Role') { 'Application' } elseif ("$($ra.type)" -eq 'Scope') { 'Delegated' } else { "$($ra.type)" }
                $perm     = $null
                $resolved = $false
                if ($res) {
                    if ($ptype -eq 'Application' -and $res.Roles.Contains("$($ra.id)"))  { $perm = $res.Roles["$($ra.id)"];  $resolved = $true }
                    if ($ptype -eq 'Delegated'   -and $res.Scopes.Contains("$($ra.id)")) { $perm = $res.Scopes["$($ra.id)"]; $resolved = $true }
                }
                if (-not $perm) { $perm = "$($ra.id)" }
                $rows.Add([pscustomobject]@{
                    ApplicationDisplayName = $a.displayName
                    ApplicationAppId       = $a.appId
                    ApplicationObjectId    = $a.id
                    ResourceAppId          = "$($rra.resourceAppId)"
                    Resource               = if ($res) { $res.DisplayName } else { '' }
                    PermissionType         = $ptype
                    PermissionId           = "$($ra.id)"
                    Permission             = $perm
                    IsHighPrivilege        = Test-HighPrivilegePermission -Permission $perm
                    Resolved               = $resolved
                })
            }
        }
    }
    return $rows
}

function Invoke-Apps {
    $apps = Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/applications?$select=id,appId,displayName,createdDateTime,signInAudience,keyCredentials,passwordCredentials,requiredResourceAccess&$top=999'
    $appRows = foreach ($a in $apps) {
        $credExpiry = @()
        foreach ($k in @($a.keyCredentials))    { if ($k.endDateTime) { $credExpiry += $k.endDateTime } }
        foreach ($p in @($a.passwordCredentials)){ if ($p.endDateTime) { $credExpiry += $p.endDateTime } }
        $nextExpiry = ($credExpiry | Sort-Object | Select-Object -First 1)
        [pscustomobject]@{
            Id                 = $a.id
            AppId              = $a.appId
            DisplayName        = $a.displayName
            CreatedDateTime    = $a.createdDateTime
            SignInAudience     = $a.signInAudience
            CredentialCount    = @($a.keyCredentials).Count + @($a.passwordCredentials).Count
            NextCredentialExpiry = $nextExpiry
        }
    }
    Export-CsvSafe -Data $appRows -Name 'AppRegistrations.csv'

    $sps = Get-GraphAll -Uri "https://graph.microsoft.com/v1.0/servicePrincipals?`$select=id,appId,displayName,appOwnerOrganizationId,servicePrincipalType,preferredSingleSignOnMode,accountEnabled,tags,createdDateTime,keyCredentials,passwordCredentials&`$top=999"
    $nonMsSps = @($sps | Where-Object { $_.appOwnerOrganizationId -ne $script:MicrosoftTenantId })

    # --- Granted permissions per enterprise app (AppPermissions.csv) ---------
    # Learn: https://learn.microsoft.com/en-us/graph/api/serviceprincipal-list-approleassignments
    #        https://learn.microsoft.com/en-us/graph/api/oauth2permissiongrant-list
    $permRows = @()
    $script:AppPermRows = @()
    $script:AppPermResourceMap = $null
    Invoke-Collector -Name 'AppPermissions' -ScriptBlock {
    Write-Log 'Apps: collecting granted permissions per enterprise app...'
    $grants = @()
    try {
        $grants = @(Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/oauth2PermissionGrants?$select=clientId,consentType,resourceId,scope,principalId')
        $script:Summary.metrics.oauth2GrantClients = @($grants | Group-Object clientId).Count
    } catch {
        Write-Log "oauth2PermissionGrants failed: $($_.Exception.Message)" -Level WARN
    }
    $assignMap = @{}
    $ai = 0; $araFailed = 0
    foreach ($sp in $nonMsSps) {
        $ai++
        if (($ai % 50) -eq 0) { Write-Log "  appRoleAssignments $ai/$($nonMsSps.Count)" }
        try {
            $assignMap["$($sp.id)"] = @(Get-GraphAll -Uri "https://graph.microsoft.com/v1.0/servicePrincipals/$($sp.id)/appRoleAssignments?`$select=resourceId,appRoleId" |
                ForEach-Object { @{ resourceId = "$($_.resourceId)"; appRoleId = "$($_.appRoleId)" } })
        } catch {
            $assignMap["$($sp.id)"] = @()
            $araFailed++
        }
    }
    if ($araFailed -gt 0) { Write-Log "appRoleAssignments failed for $araFailed of $($nonMsSps.Count) service principals." -Level WARN }
    # Resource service principals fetched once each (cache by object id)
    $resourceIds = @(
        ($assignMap.Values | ForEach-Object { $_ } | ForEach-Object { $_.resourceId }) +
        ($grants | ForEach-Object { "$($_.resourceId)" }) |
        Where-Object { $_ } | Sort-Object -Unique)
    $resourceMap = @{}
    foreach ($rid in $resourceIds) {
        try {
            $rsp = Invoke-MgGraphRequest -OutputType PSObject -Method GET -Uri "https://graph.microsoft.com/v1.0/servicePrincipals/$rid`?`$select=id,appId,displayName,appRoles,oauth2PermissionScopes"
            $roles = @{}; foreach ($r0 in @($rsp.appRoles))               { $roles["$($r0.id)"] = "$($r0.value)" }
            $scps  = @{}; foreach ($s0 in @($rsp.oauth2PermissionScopes)) { $scps["$($s0.id)"]  = "$($s0.value)" }
            $resourceMap[$rid] = @{ DisplayName = "$($rsp.displayName)"; AppId = "$($rsp.appId)"; Roles = $roles; Scopes = $scps }
        } catch {
            $resourceMap[$rid] = @{ DisplayName = ''; AppId = ''; Roles = @{}; Scopes = @{} }
        }
    }
    $clientList = @($nonMsSps | ForEach-Object {
            [pscustomobject]@{ id = "$($_.id)"; appId = "$($_.appId)"; displayName = "$($_.displayName)" } })
    $script:AppPermRows = @(ConvertTo-AppPermissionSummaryRows -ClientServicePrincipals $clientList `
        -RoleAssignmentsByClientId $assignMap -PermissionGrants $grants -ResourceServicePrincipals $resourceMap)
    Export-CsvSafe -Data $script:AppPermRows -Name 'AppPermissions.csv'
    $script:AppPermResourceMap = $resourceMap

    # Per-user delegated grants: resolve principalIds in bulk (getByIds accepts
    # up to 1000 ids per POST, Directory.Read.All - already consented).
    # https://learn.microsoft.com/en-us/graph/api/directoryobject-getbyids
    Invoke-Collector -Name 'AppDelegatedUserPermissions' -ScriptBlock {
    $principalIds = @($grants | Where-Object { "$($_.consentType)" -ne 'AllPrincipals' -and "$($_.principalId)" } |
        ForEach-Object { "$($_.principalId)" } | Sort-Object -Unique)
    $userMap = Resolve-GraphUsersById -PrincipalIds $principalIds
    $script:Summary.metrics.appDelegatedUserGrantCount = $principalIds.Count
    $dupRows = @(ConvertTo-AppDelegatedUserRows -ClientServicePrincipals $clientList `
        -PermissionGrants $grants -ResourceServicePrincipals $resourceMap -UsersById $userMap |
        Select-Object ClientDisplayName, ClientAppId, ClientServicePrincipalId, Resource, ResourceServicePrincipalId,
                      UserPrincipalName, UserDisplayName, UserId, DelegatedPermissions, HighPrivilegeDelegated)
    Export-CsvSafe -Data $dupRows -Name 'AppDelegatedUserPermissions.csv'
    }
    }
    $permRows = @($script:AppPermRows)
    $resourceMap = if ($script:AppPermResourceMap) { $script:AppPermResourceMap } else { @{} }
    $appPermBySp = @{}; $delPermBySp = @{}; $highPermBySp = @{}
    foreach ($r in $permRows) {
        $sid = $r.ClientServicePrincipalId
        $appCount = @("$($r.ApplicationPermissions)" -split '; ' | Where-Object { $_ }).Count
        $delCount = @("$($r.DelegatedPermissionsAdminConsent)" -split '; ' | Where-Object { $_ }) +
                    @("$($r.DelegatedPermissionsUserConsent)" -split '; ' | Where-Object { $_ }) | Sort-Object -Unique
        if ($appCount -gt 0) { $appPermBySp[$sid] = [int]$appPermBySp[$sid] + $appCount }
        if (@($delCount).Count -gt 0) { $delPermBySp[$sid] = [int]$delPermBySp[$sid] + @($delCount).Count }
        foreach ($hp in @("$($r.HighPrivilegeApplication)" -split '; ' | Where-Object { $_ })) {
            if (-not $highPermBySp[$sid]) { $highPermBySp[$sid] = [System.Collections.Generic.List[string]]::new() }
            $highPermBySp[$sid].Add("Application: $hp")
        }
        foreach ($hp in @("$($r.HighPrivilegeDelegated)" -split '; ' | Where-Object { $_ })) {
            if (-not $highPermBySp[$sid]) { $highPermBySp[$sid] = [System.Collections.Generic.List[string]]::new() }
            $highPermBySp[$sid].Add("Delegated: $hp")
        }
    }

    $spRows = foreach ($sp in $nonMsSps) {
        [pscustomobject]@{
            Id                        = $sp.id
            AppId                     = $sp.appId
            DisplayName               = $sp.displayName
            ServicePrincipalType      = $sp.servicePrincipalType
            AppOwnerOrganizationId    = $sp.appOwnerOrganizationId
            PreferredSingleSignOnMode = $sp.preferredSingleSignOnMode
            AccountEnabled            = $sp.accountEnabled
            Tags                      = ($sp.tags -join '; ')
            CreatedDateTime           = $sp.createdDateTime
            ApplicationPermissionCount = [int]$appPermBySp["$($sp.id)"]
            DelegatedPermissionCount   = [int]$delPermBySp["$($sp.id)"]
            HighPrivilegePermissions   = (@($highPermBySp["$($sp.id)"]) -join '; ')
        }
    }
    Export-CsvSafe -Data $spRows -Name 'EnterpriseApps.csv'
    $script:Summary.metrics.appRegistrationCount = $appRows.Count
    $script:Summary.metrics.enterpriseAppCount   = $spRows.Count
    $script:Summary.metrics.ssoSamlApps          = @($spRows | Where-Object { $_.PreferredSingleSignOnMode -eq 'saml' }).Count
    $script:Summary.metrics.ssoOidcApps          = @($spRows | Where-Object { $_.PreferredSingleSignOnMode -eq 'oidc' }).Count
    $script:Summary.metrics.appsWithApplicationPermissions = @($appPermBySp.Keys).Count
    $script:Summary.metrics.appsWithHighPrivilegePermissions = @($highPermBySp.Keys).Count
    $script:Summary.metrics.appPermissionRowCount = $permRows.Count

    # --- Requested permissions on app registrations (AppRegistrationPermissions.csv)
    # Learn: https://learn.microsoft.com/en-us/graph/api/resources/requiredresourceaccess
    $resByAppId = @{}
    foreach ($rid in $resourceMap.Keys) { if ($resourceMap[$rid].AppId) { $resByAppId[$resourceMap[$rid].AppId] = $resourceMap[$rid] } }
    $missingRes = @($apps | ForEach-Object { $_.requiredResourceAccess } | ForEach-Object { "$($_.resourceAppId)" } |
        Where-Object { $_ -and -not $resByAppId.ContainsKey($_) } | Sort-Object -Unique)
    foreach ($aid in $missingRes) {
        try {
            $rsp = @(Get-GraphAll -Uri "https://graph.microsoft.com/v1.0/servicePrincipals?`$filter=appId eq '$aid'&`$select=id,appId,displayName,appRoles,oauth2PermissionScopes" | Select-Object -First 1)
            if ($rsp.Count -gt 0) {
                $roles = @{}; foreach ($r0 in @($rsp[0].appRoles))               { $roles["$($r0.id)"] = "$($r0.value)" }
                $scps  = @{}; foreach ($s0 in @($rsp[0].oauth2PermissionScopes)) { $scps["$($s0.id)"]  = "$($s0.value)" }
                $resByAppId[$aid] = @{ DisplayName = "$($rsp[0].displayName)"; Roles = $roles; Scopes = $scps }
            }
        } catch {}
    }
    $regPermRows = @(ConvertTo-AppRegistrationPermissionRows -Applications $apps -ResourceByAppId $resByAppId)
    if ($regPermRows.Count -gt 0) { Export-CsvSafe -Data $regPermRows -Name 'AppRegistrationPermissions.csv' }
    $script:Summary.metrics.appRegistrationPermissionRowCount = $regPermRows.Count

    # Owners per app registration (Basic - one call per app)
    # https://learn.microsoft.com/en-us/graph/api/application-list-owners
    Invoke-Collector -Name 'AppOwners' -ScriptBlock {
    $owRows = [System.Collections.Generic.List[object]]::new()
    $oi = 0; $owFailed = 0
    foreach ($a in $apps) {
        $oi++
        if (($oi % 200) -eq 0) { Write-Log "  App owners: $oi/$($apps.Count) apps" }
        try {
            foreach ($o in @(Get-GraphAll -Uri "https://graph.microsoft.com/v1.0/applications/$($a.id)/owners?`$select=userPrincipalName,displayName,mail" -ErrorAction Stop)) {
                $owRows.Add([pscustomobject]@{
                    AppId         = $a.appId
                    AppName       = $a.displayName
                    OwnerUPN      = "$($o.userPrincipalName)"
                    OwnerName     = "$($o.displayName)"
                })
            }
        } catch {
            if (Test-GraphForbidden $_) { throw }
            $owFailed++
        }
    }
    if ($owFailed -gt 0) { Write-Log "App owners failed for $owFailed of $($apps.Count) apps." -Level WARN }
    Export-CsvSafe -Data $owRows.ToArray() -Name 'AppOwners.csv'
    }

    # Redirect URIs per app registration (web / spa / publicClient)
    # https://learn.microsoft.com/en-us/graph/api/resources/application
    Invoke-Collector -Name 'AppRedirectUris' -ScriptBlock {
    $ruRows = [System.Collections.Generic.List[object]]::new()
    $appsWithUris = @(Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/applications?$select=id,appId,displayName,web,spa,publicClient&$top=999')
    foreach ($a in $appsWithUris) {
        foreach ($u in @($a.web.redirectUris))        { $ruRows.Add([pscustomobject]@{ AppId = $a.appId; AppName = $a.displayName; UriType = 'Web';          RedirectUri = $u }) }
        foreach ($u in @($a.spa.redirectUris))        { $ruRows.Add([pscustomobject]@{ AppId = $a.appId; AppName = $a.displayName; UriType = 'Spa';          RedirectUri = $u }) }
        foreach ($u in @($a.publicClient.redirectUris)) { $ruRows.Add([pscustomobject]@{ AppId = $a.appId; AppName = $a.displayName; UriType = 'PublicClient'; RedirectUri = $u }) }
        if ($a.web.logoutUrl)                         { $ruRows.Add([pscustomobject]@{ AppId = $a.appId; AppName = $a.displayName; UriType = 'Logout';       RedirectUri = "$($a.web.logoutUrl)" }) }
    }
    Export-CsvSafe -Data $ruRows.ToArray() -Name 'AppRedirectUris.csv'
    }

    # Credential metadata on app registrations + service principals
    # (NEVER secretText / key material - metadata only)
    # https://learn.microsoft.com/en-us/graph/api/resources/keycredential
    # https://learn.microsoft.com/en-us/graph/api/resources/passwordcredential
    Invoke-Collector -Name 'AppCredentials' -ScriptBlock {
    $credRows = [System.Collections.Generic.List[object]]::new()
    foreach ($a in $apps) { foreach ($r in @(ConvertTo-AppCredentialRows -Owner $a -OwnerType 'Application'))      { $credRows.Add($r) } }
    foreach ($s in $nonMsSps) { foreach ($r in @(ConvertTo-AppCredentialRows -Owner $s -OwnerType 'ServicePrincipal')) { $credRows.Add($r) } }
    Export-CsvSafe -Data $credRows.ToArray() -Name 'AppCredentials.csv'
    $expiring60 = @($credRows | Where-Object { $null -ne $_.DaysToExpiry -and $_.DaysToExpiry -le 60 }).Count
    $script:Summary.metrics.appCredentialsExpiring60d = $expiring60
    }

    # SAML signing/verification certificates on enterprise apps
    # https://learn.microsoft.com/en-us/graph/api/resources/serviceprincipal
    Invoke-Collector -Name 'SamlCertificates' -ScriptBlock {
    $samlRows = @(ConvertTo-SamlCertificateRows -ServicePrincipals $nonMsSps)
    Export-CsvSafe -Data $samlRows -Name 'SamlCertificates.csv'
    $script:Summary.metrics.samlCertificatesExpiring60d = @($samlRows | Where-Object { $null -ne $_.DaysToExpiry -and $_.DaysToExpiry -le 60 }).Count
    }

    # App provisioning (SCIM) jobs per enterprise app (v1.0, Synchronization.Read.All)
    # https://learn.microsoft.com/en-us/graph/api/synchronization-synchronization-list-jobs
    Invoke-Collector -Name 'ProvisioningJobs' -ScriptBlock {
    $pjRows = [System.Collections.Generic.List[object]]::new()
    $pjFailed = 0
    foreach ($sp in $nonMsSps) {
        try {
            foreach ($j in @(Get-GraphAll -Uri "https://graph.microsoft.com/v1.0/servicePrincipals/$($sp.id)/synchronization/jobs")) {
                $pjRows.Add([pscustomobject]@{
                    AppId         = $sp.appId
                    AppName       = $sp.displayName
                    JobId         = "$($j.id)"
                    TemplateId    = "$($j.templateId)"
                    Status        = "$($j.status.code)"
                    LastRunState  = "$($j.status.lastExecution.state)"
                    LastRunTime   = "$($j.status.lastExecution.timeBegan)"
                    Paused        = ($j.status.code -eq 'Paused')
                })
            }
        } catch {
            if (Test-GraphForbidden $_) { throw }
            # 404 = the app simply has no provisioning - normal, not logged
            if ($_.Exception.Message -notmatch '404|NotFound|does not exist') { $pjFailed++ }
        }
    }
    if ($pjFailed -gt 0) { Write-Log "synchronization/jobs failed for $pjFailed of $($nonMsSps.Count) service principals." -Level WARN }
    Export-CsvSafe -Data $pjRows.ToArray() -Name 'ProvisioningJobs.csv'
    }
}

function Invoke-AppSignIns {
    # Last sign-in per type for every service principal (incl. first-party and
    # managed identities), from the Entra sign-in logs (beta) plus the service
    # principal sign-in activity report (preview). Source role only.
    $windowStart    = [datetime]::UtcNow.AddDays(-$SignInLookbackDays)
    $windowStartIso = $windowStart.ToString('o')
    $script:Summary.metrics.appSignInWindowDays = $SignInLookbackDays
    $fmtN = { param($n) ([int]$n).ToString('N0', [System.Globalization.CultureInfo]::InvariantCulture) }

    # 1. All service principals
    Write-Log 'AppSignIns 1/4: listing service principals...'
    $sps = Get-GraphAll -Uri "https://graph.microsoft.com/v1.0/servicePrincipals?`$select=id,appId,displayName,servicePrincipalType,appOwnerOrganizationId,accountEnabled,preferredSingleSignOnMode,tags&`$top=999"
    $spList = @(foreach ($sp in $sps) {
        [pscustomobject]@{
            id                        = $sp.id
            appId                     = $sp.appId
            displayName               = $sp.displayName
            ServicePrincipalType      = "$($sp.servicePrincipalType)"
            IsMicrosoftFirstParty     = ("$($sp.appOwnerOrganizationId)" -eq $script:MicrosoftTenantId)
            IsManagedIdentity         = ("$($sp.servicePrincipalType)" -eq 'ManagedIdentity')
            AccountEnabled            = $sp.accountEnabled
            PreferredSingleSignOnMode = "$($sp.preferredSingleSignOnMode)"
        }
    })
    Write-Log ("  {0} service principals ({1} Microsoft first-party, {2} managed identities)" -f
        (& $fmtN $spList.Count), (& $fmtN @($spList | Where-Object IsMicrosoftFirstParty).Count), (& $fmtN @($spList | Where-Object IsManagedIdentity).Count))

    # 2. Activity report (beta, preview) - last activity ever per app
    Write-Log 'AppSignIns 2/4: reading service principal sign-in activity report (preview)...'
    $reportUnavailable = $false
    $actMap = @{}
    try {
        $acts = Get-GraphAll -Uri 'https://graph.microsoft.com/beta/reports/servicePrincipalSignInActivities'
        foreach ($a in $acts) {
            $d1 = "$($a.lastSignInActivity.lastSignInDateTime)"
            $d2 = "$($a.delegatedClientSignInActivity.lastSignInDateTime)"
            $d3 = "$($a.delegatedResourceSignInActivity.lastSignInDateTime)"
            $d4 = "$($a.applicationAuthenticationClientSignInActivity.lastSignInDateTime)"
            $d5 = "$($a.applicationAuthenticationResourceSignInActivity.lastSignInDateTime)"
            $latest = @(@($d1, $d2, $d3, $d4, $d5) | Where-Object { $_ } | ForEach-Object { [datetime]$_ } | Sort-Object -Descending | Select-Object -First 1)
            if ($latest.Count -gt 0) { $latest = $latest[0] } else { $latest = $null }
            $actMap[$a.appId] = [pscustomobject]@{
                LastActivityReport    = $d1
                LastDelegatedClient   = $d2
                LastDelegatedResource = $d3
                LastAppOnlyClient     = $d4
                LastAppOnlyResource   = $d5
                LastActivityDate      = $latest
            }
        }
        Write-Log ("  activity for {0} apps" -f (& $fmtN $actMap.Count))
    } catch {
        if (Test-GraphForbidden $_) {
            Write-Log "servicePrincipalSignInActivities not accessible (403/no licence) - continuing without the activity report." -Level WARN
            $reportUnavailable = $true
        } else { throw }
    }
    $script:Summary.metrics.spSignInActivityUnavailable = $reportUnavailable

    # 3. Sign-in logs per event type - every non-Microsoft app (the activity
    #    report is preview and has shown months-old dates for apps in daily use,
    #    so it is never used to skip apps). Microsoft first-party apps are
    #    report-only unless -IncludeMicrosoftAppsInSignInLogs is given.
    $logsUnavailable = $false
    $lastByType = @{}
    $queriedApps = [System.Collections.Generic.HashSet[string]]::new()
    $script:AppSignInLogsRan = $false
    $script:AppSignInLogsUnavailable = $false   # mirror: block-local $logsUnavailable can't escape the wrapper
    Invoke-Collector -Name 'AppSignInLogs' -ScriptBlock {
    $script:AppSignInLogsRan = $true
    $plan = Get-AppSignInQueryPlan -ServicePrincipals $spList -IncludeMicrosoftApps:$IncludeMicrosoftAppsInSignInLogs
    $byApp = @($plan | Group-Object AppId)
    $msReportOnly = if ($IncludeMicrosoftAppsInSignInLogs) { 0 } else { @($spList | Where-Object IsMicrosoftFirstParty).Count }
    if ($IncludeMicrosoftAppsInSignInLogs) {
        Write-Log ("AppSignIns 3/4: sign-in logs - all {0} apps, {1} queries planned" -f (& $fmtN $byApp.Count), (& $fmtN $plan.Count))
    } else {
        Write-Log ("AppSignIns 3/4: sign-in logs - {0} non-Microsoft apps, {1} queries planned; {2} Microsoft first-party apps report-only (use -IncludeMicrosoftAppsInSignInLogs to query them)" -f
            (& $fmtN $byApp.Count), (& $fmtN $plan.Count), (& $fmtN $msReportOnly))
    }
    $spInfo = @{}
    foreach ($sp in $spList) { $spInfo[$sp.appId] = $sp }
    $totalApps = $byApp.Count
    $evLabel = @{ interactiveUser = 'interactive'; nonInteractiveUser = 'non-interactive'; servicePrincipal = 'service principal'; managedIdentity = 'managed identity' }
    $i = 0
    $totalSw = [System.Diagnostics.Stopwatch]::StartNew()
    $emitResult = {
        param($Index, [string]$AppId, $Types, $Last, [int]$QCount, [double]$Seconds)
        $sp    = $spInfo[$AppId]
        $name  = if ($sp) { $sp.displayName } else { $AppId }
        $parts = foreach ($t in $Types) {
            $d = if ($Last) { $Last[$t] } else { $null }
            "{0} {1}" -f $evLabel[$t], $(if ($d) { ([datetime]$d).ToString('yyyy-MM-dd') } else { '-' })
        }
        $e = $totalSw.Elapsed
        $elapsedText = if ($e.TotalHours -ge 1) { $e.ToString('h\:mm\:ss') } else { $e.ToString('mm\:ss') }
        $eta = Get-AppSignInEta -Done $Index -Total $totalApps -Elapsed $e
        $etaText = ''
        if ($eta) {
            $etaText = if ($eta.TotalMinutes -ge 1) { ", ETA ~{0} min" -f [int][math]::Round($eta.TotalMinutes) } else { ", ETA ~{0} s" -f [int][math]::Round($eta.TotalSeconds) }
        }
        $appSecs = $Seconds.ToString('N1', [System.Globalization.CultureInfo]::InvariantCulture)
        Write-Log ("[{0,3}/{1}] {2}: {3} ({4} queries, {5} s) | elapsed {6}{7}" -f $Index, $totalApps, $name, ($parts -join ', '), $QCount, $appSecs, $elapsedText, $etaText)
        Write-Progress -Activity 'AppSignIns' -Status ("[{0}/{1}] {2} done" -f $Index, $totalApps, $name) -PercentComplete ([math]::Min(100, 100.0 * $Index / $totalApps))
    }
    # Parallel path: the Graph SDK auth context is a process-level singleton, so
    # ForEach-Object -Parallel runspaces reuse the connection. Only taken when
    # the real SDK cmdlet is loaded (a function/mock of the same name means we
    # are in a test or a fallback context - stay sequential there).
    $worker = {
        $appId  = $_.Name
        $types  = @($_.Group.EventType)
        $sync   = $using:sync
        $winIso = $using:windowStartIso
        Import-Module Microsoft.Graph.Authentication -ErrorAction SilentlyContinue
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $last = @{}; $q = 0; $forbidden = $false; $authBroken = $false
        foreach ($t in $types) {
            if ($sync.Stop) { break }
            $q++
            $uri = "https://graph.microsoft.com/beta/auditLogs/signIns?`$filter=appId eq '$appId' and createdDateTime ge $winIso and signInEventTypes/any(t: t eq '$t')&`$top=1&`$select=createdDateTime"
            $attempt = 0; $resp = $null
            while ($true) {
                try { $resp = Invoke-MgGraphRequest -Method GET -Uri $uri -OutputType PSObject; break }
                catch {
                    $attempt++
                    $status = $null
                    try { if ($_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode } } catch {}
                    if ($status -eq 403 -or "$($_.Exception.Message)" -match '(?i)Authentication_RequestFromNonPremiumTenantOrB2CTenant|license') {
                        $forbidden = $true; $sync.Stop = $true; break
                    }
                    if ("$($_.Exception.Message)" -match '(?i)authentication needed|connect-mggraph|not recognized') {
                        $authBroken = $true; $sync.Stop = $true; break
                    }
                    if (($status -eq 429 -or $status -eq 503) -and $attempt -le 5) {
                        $wait = 10
                        try { $ra = $_.Exception.Response.Headers['Retry-After']; if ($ra) { $wait = [int]($ra | Select-Object -First 1) } } catch {}
                        Start-Sleep -Seconds $wait
                        continue
                    }
                    if (($status -eq 500 -or $status -eq 502 -or $status -eq 504) -and $attempt -le 5) {
                        Start-Sleep -Seconds ([math]::Min(5 * [math]::Pow(2, $attempt - 1), 30))
                        continue
                    }
                    $sync.Errors.Add("$appId / $t : $($_.Exception.Message)")
                    break
                }
            }
            if ($forbidden -or $authBroken) { break }
            # The signIns endpoint returns a collection: unwrap .value[0].
            # (Invoke-GraphFirst cannot be called inside ForEach-Object -Parallel.)
            $first = $null
            if ($resp) {
                if ($resp.PSObject.Properties.Name -contains 'value') { $first = @($resp.value)[0] }
                else { $first = $resp }
            }
            if ($first -and $first.createdDateTime) { $last[$t] = [datetime]$first.createdDateTime }
        }
        $sw.Stop()
        [pscustomobject]@{ AppId = $appId; Types = $types; LastByType = $last; Queries = $q; Seconds = $sw.Elapsed.TotalSeconds; Forbidden = $forbidden; AuthBroken = $authBroken }
    }
    $mgCmdlet = (Get-Command Invoke-MgGraphRequest -ErrorAction SilentlyContinue).CommandType -eq 'Cmdlet'
    $parallel = ($SignInQueryThrottle -gt 1 -and $byApp.Count -gt 1 -and $mgCmdlet)
    try {
        if ($parallel) {
            Write-Log "  running sign-in queries in parallel (throttle $SignInQueryThrottle)"
            $sync = [hashtable]::Synchronized(@{ Stop = $false; Errors = [System.Collections.Concurrent.ConcurrentBag[string]]::new() })
            $authBrokenCount = 0
            $byApp | ForEach-Object -Parallel $worker -ThrottleLimit $SignInQueryThrottle | ForEach-Object {
                $r = $_
                $i++
                if ($r.AuthBroken) { $authBrokenCount++ }
                if ($r.Forbidden) { $logsUnavailable = $true; $script:AppSignInLogsUnavailable = $true }
                if ($r.LastByType.Count -gt 0) { $lastByType[$r.AppId] = $r.LastByType }
                [void]$queriedApps.Add($r.AppId)
                & $emitResult $i $r.AppId $r.Types $r.LastByType $r.Queries $r.Seconds
            }
            foreach ($e in $sync.Errors) { Write-Log "Sign-in query failed: $e" -Level WARN }
            if ($logsUnavailable) { Write-Log "Sign-in logs not accessible (403/no licence - Entra ID P1 required). Remaining queries skipped." -Level WARN }
            if ($authBrokenCount -gt 0) {
                Write-Log "Parallel runspaces could not reuse the Graph context for $authBrokenCount app(s) - re-querying them sequentially." -Level WARN
                $byApp = @($byApp | Where-Object { $queriedApps -notcontains $_.Name -or @($lastByType[$_.Name]).Count -eq 0 })
            }
        }
        if (-not $parallel -or $authBrokenCount -gt 0) {
        :apps foreach ($g in $byApp) {
            if ($logsUnavailable) { break }
            if ($queriedApps.Contains($g.Name) -and $lastByType[$g.Name]) { continue }
            $i++
            $sp   = $spInfo[$g.Name]
            $name = if ($sp) { $sp.displayName } else { $g.Name }
            $types = @($g.Group.EventType)
            [void]$queriedApps.Add($g.Name)
            $appSw  = [System.Diagnostics.Stopwatch]::StartNew()
            $qCount = 0
            foreach ($q in $g.Group) {
                $qCount++
                $ctx = "$name / $($q.EventType)"
                $uri = "https://graph.microsoft.com/beta/auditLogs/signIns?`$filter=appId eq '$($q.AppId)' and createdDateTime ge $windowStartIso and signInEventTypes/any(t: t eq '$($q.EventType)')&`$top=1&`$select=createdDateTime"
                try {
                    $hit = Invoke-GraphFirst -Uri $uri -Context $ctx
                    if ($hit -and $hit.createdDateTime) {
                        if (-not $lastByType[$q.AppId]) { $lastByType[$q.AppId] = @{} }
                        $lastByType[$q.AppId][$q.EventType] = [datetime]$hit.createdDateTime
                    }
                } catch {
                    if (Test-GraphForbidden $_) {
                        Write-Log "Sign-in logs not accessible (403/no licence - Entra ID P1 required) on $ctx. Remaining queries skipped." -Level WARN
                        $logsUnavailable = $true
                        $script:AppSignInLogsUnavailable = $true
                        break apps
                    }
                    Write-Log "Sign-in query failed for ${ctx}: $($_.Exception.Message)" -Level WARN
                }
            }
            $appSw.Stop()
            & $emitResult $i $g.Name $types $lastByType[$g.Name] $qCount $appSw.Elapsed.TotalSeconds
        }
        }
    } finally {
        Write-Progress -Activity 'AppSignIns' -Completed
    }
    $script:Summary.metrics.signInLogsUnavailable = $logsUnavailable
    }
    if ($script:AppSignInLogsUnavailable) { $logsUnavailable = $true }
    if (-not $script:AppSignInLogsRan) {
        # Level-skipped (Basic): mark logs unavailable so statuses report Unknown, not stale-report verdicts
        $logsUnavailable = $true
        $script:Summary.metrics.signInLogsUnavailable = $true
    }

    # 4. Write AppSignInActivity.csv (no user names stored)
    Write-Log 'AppSignIns 4/4: writing AppSignInActivity.csv'
    $rows = foreach ($sp in $spList) {
        $lt  = $lastByType[$sp.appId]
        $act = $actMap[$sp.appId]
        $mi  = $sp.IsManagedIdentity
        $fmt = { param($d) if ($d) { ([datetime]$d).ToUniversalTime().ToString('o') } else { '' } }
        $lInt = if ($mi) { 'n/a' } elseif ($lt -and $lt['interactiveUser'])     { & $fmt $lt['interactiveUser'] }     else { '' }
        $lNon = if ($mi) { 'n/a' } elseif ($lt -and $lt['nonInteractiveUser'])  { & $fmt $lt['nonInteractiveUser'] }  else { '' }
        $lSpn = if ($mi) { 'n/a' } elseif ($lt -and $lt['servicePrincipal'])    { & $fmt $lt['servicePrincipal'] }    else { '' }
        $lMi  = if (-not $mi) { 'n/a' } elseif ($lt -and $lt['managedIdentity']) { & $fmt $lt['managedIdentity'] }    else { '' }
        $logDates = @()
        if ($lt) { $logDates = @($lt.Values) }
        $repDates = @()
        $maxRep = $null
        if ($act) {
            $repDates = @($act.LastActivityReport, $act.LastDelegatedClient, $act.LastDelegatedResource, $act.LastAppOnlyClient, $act.LastAppOnlyResource | Where-Object { $_ } | ForEach-Object { [datetime]$_ })
            $maxRep = $act.LastActivityDate
        }
        $all = @($logDates) + @($repDates)
        $lastSeen = $null
        if ($all.Count -gt 0) { $lastSeen = @($all | Sort-Object -Descending | Select-Object -First 1)[0] }
        $status = Get-AppSignInStatus -LogDates $logDates -LastReportDate $maxRep -WindowStart $windowStart -LogsUnavailable:$logsUnavailable -ReportUnavailable:$reportUnavailable -ReportOnly:(-not $queriedApps.Contains($sp.appId))
        [pscustomobject]@{
            ServicePrincipalId       = $sp.id
            AppId                    = $sp.appId
            DisplayName              = $sp.displayName
            ServicePrincipalType     = $sp.ServicePrincipalType
            IsMicrosoftFirstParty    = $sp.IsMicrosoftFirstParty
            IsManagedIdentity        = $sp.IsManagedIdentity
            AccountEnabled           = $sp.AccountEnabled
            PreferredSingleSignOnMode= $sp.PreferredSingleSignOnMode
            Status                   = $status
            SignInLogsQueried        = $queriedApps.Contains($sp.appId)
            LastSeenAny              = if ($lastSeen) { & $fmt $lastSeen } else { '' }
            DaysSinceLastSeen        = if ($lastSeen) { [int]([datetime]::UtcNow - $lastSeen).TotalDays } else { '' }
            LastInteractiveUser      = $lInt
            LastNonInteractiveUser   = $lNon
            LastServicePrincipal     = $lSpn
            LastManagedIdentity      = $lMi
            LastActivityReport       = if ($act) { & $fmt $act.LastActivityReport } else { '' }
            LastDelegatedClient      = if ($act) { & $fmt $act.LastDelegatedClient } else { '' }
            LastDelegatedResource    = if ($act) { & $fmt $act.LastDelegatedResource } else { '' }
            LastAppOnlyClient        = if ($act) { & $fmt $act.LastAppOnlyClient } else { '' }
            LastAppOnlyResource      = if ($act) { & $fmt $act.LastAppOnlyResource } else { '' }
            EntraPortalUrl           = "https://entra.microsoft.com/#view/Microsoft_AAD_IAM/ManagedAppMenuBlade/~/Overview/objectId/$($sp.id)/appId/$($sp.appId)"
        }
    }
    Export-CsvSafe -Data $rows -Name 'AppSignInActivity.csv'
    $statusText = (@($rows) | Group-Object Status | Sort-Object Name | ForEach-Object { "{0} {1}" -f $_.Name, $_.Count }) -join ', '
    Write-Log "  $statusText"

    # 5. Metrics
    foreach ($g in (@($rows) | Group-Object Status)) { $script:Summary.metrics["appStatus_$($g.Name)"] = $g.Count }
    $script:Summary.metrics.appsActiveInWindowNonMicrosoft    = @($rows | Where-Object { $_.Status -eq 'ActiveInWindow' -and -not $_.IsMicrosoftFirstParty }).Count
    $script:Summary.metrics.managedIdentitiesActiveInWindow   = @($rows | Where-Object { $_.Status -eq 'ActiveInWindow' -and $_.IsManagedIdentity }).Count
}

function Invoke-Exchange {
    if (-not $script:ExoConnected) {
        if (-not (Test-GraphSession)) { throw "EXO PowerShell unavailable and this process has no Graph session - rerun this section in the Graph process" }
        Invoke-ExchangeFallback
        return
    }
    $mbxProps = @('RecipientTypeDetails','PrimarySmtpAddress','EmailAddresses','ArchiveStatus','ArchiveGuid',
        'LitigationHoldEnabled','InPlaceHolds','ComplianceTagHoldApplied','RetentionHoldEnabled','DelayHoldApplied',
        'ForwardingSmtpAddress','ForwardingAddress','DeliverToMailboxAndForward',
        'HiddenFromAddressListsEnabled','RetentionPolicy','WhenCreated','ProhibitSendReceiveQuota','UserPrincipalName',
        'GrantSendOnBehalfTo','DisplayName','Alias','ExchangeGuid',
        'AutoExpandingArchiveEnabled','DisabledArchiveGuid','ArchiveQuota','ArchiveWarningQuota',
        'LegacyExchangeDN')
    Write-Log "Fetching all mailboxes (may take a while)..."
    $mailboxes = Get-EXOMailbox -ResultSize Unlimited -Properties $mbxProps

    # If DisabledArchiveGuid is not returned by Get-EXOMailbox, fall back to a single
    # Get-Mailbox pass (read-only) so the readiness report can spot demoted archives.
    $disabledArchiveMap = @{}
    if ($mailboxes.Count -gt 0 -and -not ($mailboxes[0].PSObject.Properties.Name -contains 'DisabledArchiveGuid')) {
        Write-Log "DisabledArchiveGuid not returned by Get-EXOMailbox - falling back to Get-Mailbox." -Level WARN
        try {
            Get-Mailbox -ResultSize Unlimited -ErrorAction Stop |
                ForEach-Object { if ($_.DisabledArchiveGuid -and "$($_.DisabledArchiveGuid)" -notmatch '^0{8}-') { $disabledArchiveMap[[string]$_.ExchangeGuid] = [string]$_.DisabledArchiveGuid } }
        } catch { Write-Log "Get-Mailbox DisabledArchiveGuid fallback failed: $($_.Exception.Message)" -Level WARN }
    }
    $script:Summary.metrics.holdsUnknown = $false
    # DelayReleaseHoldApplied is not supported by Get-EXOMailbox -Properties; fetched via Get-Mailbox for all
    $delayRelease = @{}
    try {
        Get-Mailbox -ResultSize Unlimited -Filter 'DelayReleaseHoldApplied -eq $true' -ErrorAction Stop |
            ForEach-Object { $delayRelease[[string]$_.ExchangeGuid] = $true }
    } catch { Write-Log "DelayReleaseHoldApplied could not be fetched: $($_.Exception.Message)" -Level WARN }

    $stats = @{}
    $statRows = [System.Collections.Generic.List[object]]::new()
    $auxWarnLogged = $false
    # Basic level skips the per-mailbox Get-MailboxLocation loop
    $auxLevelOk = Test-CollectorLevel -Name 'AuxArchiveCount'
    if (-not $auxLevelOk) { Invoke-Collector -Name 'AuxArchiveCount' -ScriptBlock {} }  # records 'Skipped'
    # Basic level skips the per-mailbox RecoverableItems folder-size loop
    # (RecoverableItemsGB is NOT included in totalMailboxGB - reported separately)
    $riLevelOk = Test-CollectorLevel -Name 'RecoverableItemsSize'
    if (-not $riLevelOk) { Invoke-Collector -Name 'RecoverableItemsSize' -ScriptBlock {} }  # records 'Skipped'
    $i = 0
    foreach ($m in $mailboxes) {
        $i++
        if (($i % 50) -eq 0) { Write-Log "  MailboxStatistics $i/$($mailboxes.Count)" }
        try {
            $s = Get-EXOMailboxStatistics -Identity $m.ExchangeGuid.Guid -ErrorAction Stop
            $sizeGB = ConvertTo-GB $s.TotalItemSize
            $stats[$m.ExchangeGuid.Guid] = $sizeGB
            $row = [ordered]@{
                UserPrincipalName    = $m.UserPrincipalName
                DisplayName          = $m.DisplayName
                TotalItemSizeGB      = $sizeGB
                ItemCount            = $s.ItemCount
                LastUserActionTime   = $s.LastUserActionTime
                ArchiveItemSizeGB    = $null
                ArchiveItemCount     = $null
                AuxArchiveCount      = $null
                RecoverableItemsGB   = $null
            }
            if ($riLevelOk) {
                try {
                    $ri = @(Get-EXOMailboxFolderStatistics -Identity $m.ExchangeGuid.Guid -FolderScope RecoverableItems -ErrorAction Stop)
                    $row.RecoverableItemsGB = [math]::Round(($ri | ForEach-Object { ConvertTo-GB $_.FolderSize } | Measure-Object -Sum).Sum, 2)
                } catch {
                    $row.RecoverableItemsGB = $null
                    if (-not $auxWarnLogged) {
                        Write-Log "Get-EXOMailboxFolderStatistics RecoverableItems failed (skipping): $($_.Exception.Message)" -Level WARN
                        $auxWarnLogged = $true
                    }
                }
            }
            if ($m.ArchiveStatus -eq 'Active') {
                try {
                    $a = Get-EXOMailboxStatistics -Identity $m.ExchangeGuid.Guid -Archive -ErrorAction Stop
                    $row.ArchiveItemSizeGB = ConvertTo-GB $a.TotalItemSize
                    $row.ArchiveItemCount = $a.ItemCount
                } catch {}
            }
            if ($auxLevelOk -and ($m.ArchiveStatus -eq 'Active' -or $m.AutoExpandingArchiveEnabled)) {
                try {
                    # -MailboxLocationType AuxArchive fails ("type supports multiple mailbox
                    # locations"); -User returns all locations, count the AuxArchive ones.
                    $loc = @(Get-MailboxLocation -User $m.ExchangeGuid.Guid -ErrorAction Stop | Where-Object { $_.MailboxLocationType -eq 'AuxArchive' })
                    $row.AuxArchiveCount = $loc.Count
                } catch {
                    $row.AuxArchiveCount = $null
                    if (-not $auxWarnLogged) {
                        Write-Log "Get-MailboxLocation AuxArchive failed (counting disabled): $($_.Exception.Message)" -Level WARN
                        $auxWarnLogged = $true
                    }
                }
            }
            $statRows.Add([pscustomobject]$row)
        } catch {
            Write-Log "Statistics failed for $($m.UserPrincipalName): $($_.Exception.Message)" -Level WARN
        }
    }
    Export-CsvSafe -Data $statRows.ToArray() -Name 'MailboxStatistics.csv'

    $statAux = @{}
    foreach ($sr in $statRows) { $statAux[$sr.UserPrincipalName] = $sr.AuxArchiveCount }

    # SMTP client (AUTH) submission: org default + per-mailbox overrides
    # https://learn.microsoft.com/en-us/exchange/clients-and-mobile-in-exchange-online/authenticated-client-smtp-submission
    Invoke-Collector -Name 'SmtpClientAuth' -ScriptBlock {
    try {
        $tc = Get-TransportConfig -ErrorAction Stop
        Export-CsvSafe -Data @([pscustomobject]@{ Scope = 'Organization'; Identity = ''; SmtpClientAuthenticationDisabled = $tc.SmtpClientAuthenticationDisabled }) -Name 'SmtpClientAuthOrg.csv'
        $script:SmtpClientAuthOrgDisabled = $tc.SmtpClientAuthenticationDisabled
    } catch { Write-Log "Get-TransportConfig failed: $($_.Exception.Message)" -Level WARN }
    }
    Invoke-Collector -Name 'SmtpClientAuthPerMailbox' -ScriptBlock {
    if (-not (Test-ExoCmdlet -Name 'Get-CASMailbox')) { return }
    try {
        $smtpMbxRows = [System.Collections.Generic.List[object]]::new()
        foreach ($c in @(Get-CASMailbox -ResultSize Unlimited -ErrorAction Stop)) {
            # Only record per-mailbox overrides (null = inherits org setting)
            if ($null -ne $c.SmtpClientAuthenticationDisabled) {
                $smtpMbxRows.Add([pscustomobject]@{ Scope = 'Mailbox'; Identity = "$($c.PrimarySmtpAddress)"; SmtpClientAuthenticationDisabled = $c.SmtpClientAuthenticationDisabled })
            }
        }
        $smtpMbx = $smtpMbxRows.ToArray()
        if ($smtpMbx.Count -gt 0) {
            Export-CsvSafe -Data $smtpMbx -Name 'SmtpClientAuthMailboxes.csv'
        }
    } catch { Write-Log "Get-CASMailbox failed: $($_.Exception.Message)" -Level WARN }
    }

    $mbxRows = foreach ($m in $mailboxes) {
        $holdReasons = [System.Collections.Generic.List[string]]::new()
        if ($m.LitigationHoldEnabled) { $holdReasons.Add('LitigationHold') }
        if (@($m.InPlaceHolds).Count -gt 0) { $holdReasons.Add('InPlaceHold/eDiscovery') }
        if ($m.ComplianceTagHoldApplied) { $holdReasons.Add('ComplianceTagHold') }
        if ($m.RetentionHoldEnabled) { $holdReasons.Add('RetentionHold') }
        if ($m.DelayHoldApplied) { $holdReasons.Add('DelayHold') }
        if ($delayRelease.ContainsKey([string]$m.ExchangeGuid)) { $holdReasons.Add('DelayReleaseHold') }
        $sizeGB = $stats[$m.ExchangeGuid.Guid]
        [pscustomobject]@{
            UserPrincipalName         = $m.UserPrincipalName
            DisplayName               = $m.DisplayName
            Alias                     = $m.Alias
            RecipientTypeDetails      = "$($m.RecipientTypeDetails)"
            PrimarySmtpAddress        = $m.PrimarySmtpAddress
            EmailAddresses            = ($m.EmailAddresses -join '; ')
            TotalItemSizeGB           = $sizeGB
            ArchiveStatus             = "$($m.ArchiveStatus)"
            ArchiveGuid               = $m.ArchiveGuid
            AutoExpandingArchiveEnabled = [bool]$m.AutoExpandingArchiveEnabled
            DisabledArchiveGuid       = if ($m.PSObject.Properties.Name -contains 'DisabledArchiveGuid') { "$($m.DisabledArchiveGuid)" } else { "$($disabledArchiveMap[[string]$m.ExchangeGuid])" }
            ArchiveQuota              = "$($m.ArchiveQuota)"
            ArchiveWarningQuota       = "$($m.ArchiveWarningQuota)"
            AuxArchiveCount           = $statAux[$m.UserPrincipalName]
            HasAnyHold                = ($holdReasons.Count -gt 0)
            HoldReasons               = ($holdReasons -join '; ')
            LitigationHoldEnabled     = $m.LitigationHoldEnabled
            InPlaceHolds              = (@($m.InPlaceHolds) -join '; ')
            ForwardingSmtpAddress     = "$($m.ForwardingSmtpAddress)"
            ForwardingAddress         = "$($m.ForwardingAddress)"
            DeliverToMailboxAndForward= $m.DeliverToMailboxAndForward
            HiddenFromAddressListsEnabled = $m.HiddenFromAddressListsEnabled
            RetentionPolicy           = "$($m.RetentionPolicy)"
            GrantSendOnBehalfTo       = (@($m.GrantSendOnBehalfTo) -join '; ')
            WhenCreated               = $m.WhenCreated
            ProhibitSendReceiveQuota  = "$($m.ProhibitSendReceiveQuota)"
            LegacyExchangeDN          = "$($m.LegacyExchangeDN)"
            X500Addresses             = (@($m.EmailAddresses | Where-Object { "$_" -match '^x500:' }) -join '; ')
            IsLarge50GB               = ($sizeGB -gt 50)
            IsLarge100GB              = ($sizeGB -gt 100)
        }
    }
    Export-CsvSafe -Data $mbxRows -Name 'Mailboxes.csv'

    $holdRows = @($mbxRows | Where-Object HasAnyHold)
    if ($holdRows.Count -gt 0) { Export-CsvSafe -Data $holdRows -Name 'MailboxHolds.csv' }

    # Permissions on shared/resource mailboxes
    Invoke-Collector -Name 'MailboxPermissions' -ScriptBlock {
    $shared = @($mailboxes | Where-Object { "$($_.RecipientTypeDetails)" -in 'SharedMailbox','RoomMailbox','EquipmentMailbox' })
    $permRows = [System.Collections.Generic.List[object]]::new()
    foreach ($m in $shared) {
        try {
            foreach ($p in (Get-EXOMailboxPermission -Identity $m.ExchangeGuid.Guid | Where-Object { -not $_.IsInherited -and $_.User -notmatch 'NT AUTHORITY\\SELF' })) {
                $permRows.Add([pscustomobject]@{
                    Mailbox       = $m.UserPrincipalName
                    MailboxType   = "$($m.RecipientTypeDetails)"
                    User          = "$($p.User)"
                    AccessRights  = ($p.AccessRights -join '; ')
                    Deny          = $p.Deny
                })
            }
        } catch {}
    }
    if ($permRows.Count -gt 0) { Export-CsvSafe -Data $permRows.ToArray() -Name 'MailboxPermissions.csv' }
    }

    Invoke-Collector -Name 'SendAsPermissions' -ScriptBlock {
    try {
        $sendAs = foreach ($m in $mailboxes) {
            Get-EXORecipientPermission -Identity $m.ExchangeGuid.Guid -ErrorAction SilentlyContinue |
                Where-Object { $_.Trustee -notmatch 'NT AUTHORITY\\SELF' } |
                ForEach-Object { [pscustomobject]@{ Mailbox = $m.UserPrincipalName; Trustee = "$($_.Trustee)"; AccessRights = ($_.AccessRights -join '; ') } }
        }
        if ($sendAs) { Export-CsvSafe -Data @($sendAs) -Name 'SendAsPermissions.csv' }
    } catch {}
    }

    # Distribution groups
    $dgRows = foreach ($dg in (Get-DistributionGroup -ResultSize Unlimited)) {
        $mc = $null
        $dgId = if ($dg.Guid) { "$($dg.Guid)" } else { "$($dg.PrimarySmtpAddress)" }
        try { $mc = @(Get-DistributionGroupMember -Identity $dgId -ResultSize Unlimited).Count } catch {}
        [pscustomobject]@{
            Name              = $dg.DisplayName
            Alias             = $dg.Alias
            PrimarySmtpAddress= $dg.PrimarySmtpAddress
            GroupType         = "$($dg.GroupType)"
            RecipientTypeDetails = "$($dg.RecipientTypeDetails)"
            MemberCount       = $mc
            ManagedBy         = (@($dg.ManagedBy) -join '; ')
            HiddenFromAddressLists = $dg.HiddenFromAddressListsEnabled
        }
    }
    $ddgRows = foreach ($ddg in (Get-DynamicDistributionGroup -ResultSize Unlimited -ErrorAction SilentlyContinue)) {
        [pscustomobject]@{
            Name               = $ddg.DisplayName
            Alias              = $ddg.Alias
            PrimarySmtpAddress = $ddg.PrimarySmtpAddress
            GroupType          = 'DynamicDistribution'
            RecipientTypeDetails = "$($ddg.RecipientTypeDetails)"
            MemberCount        = $null
            ManagedBy          = (@($ddg.ManagedBy) -join '; ')
            HiddenFromAddressLists = $null
            RecipientFilter    = $ddg.RecipientFilter
        }
    }
    $allDg = @($dgRows) + @($ddgRows)
    if ($allDg.Count -gt 0) { Export-CsvSafe -Data $allDg -Name 'DistributionGroups.csv' }

    $contacts = Get-MailContact -ResultSize Unlimited -ErrorAction SilentlyContinue |
        Select-Object DisplayName, Alias, PrimarySmtpAddress, ExternalEmailAddress, HiddenFromAddressListsEnabled
    if ($contacts) { Export-CsvSafe -Data @($contacts) -Name 'MailContacts.csv' }

    $mailUsers = Get-MailUser -ResultSize Unlimited -ErrorAction SilentlyContinue |
        Select-Object DisplayName, Alias, UserPrincipalName, PrimarySmtpAddress, ExternalEmailAddress
    if ($mailUsers) { Export-CsvSafe -Data @($mailUsers) -Name 'MailUsers.csv' }

    Export-CsvSafe -Data @(Get-AcceptedDomain | Select-Object DomainName, DomainType, Default, InitiallyProvisioned) -Name 'AcceptedDomains.csv'
    $inConn = @(Get-InboundConnector -ErrorAction SilentlyContinue | Select-Object Name, Enabled, ConnectorType, SenderDomains, SenderIPAddresses, RequireTls, TlsSenderCertificateName)
    if ($inConn) { Export-CsvSafe -Data $inConn -Name 'InboundConnectors.csv' }
    $outConn = @(Get-OutboundConnector -ErrorAction SilentlyContinue | Select-Object Name, Enabled, ConnectorType, RecipientDomains, SmartHosts, UseMxRecord, TlsSettings)
    if ($outConn) { Export-CsvSafe -Data $outConn -Name 'OutboundConnectors.csv' }
    $trules = @(Get-TransportRule -ErrorAction SilentlyContinue | Select-Object Name, State, Priority, Mode, Description)
    if ($trules) { Export-CsvSafe -Data $trules -Name 'TransportRules.csv' }
    $jrules = @(Get-JournalRule -ErrorAction SilentlyContinue | Select-Object Name, Enabled, JournalEmailAddress, Scope, Recipient)
    if ($jrules) { Export-CsvSafe -Data $jrules -Name 'JournalRules.csv' }
    $dkim = @(Get-DkimSigningConfig -ErrorAction SilentlyContinue | Select-Object Domain, Enabled, Status, Selector1CNAME, Selector2CNAME)
    if ($dkim) { Export-CsvSafe -Data $dkim -Name 'DkimSigningConfig.csv' }
    $rd = @(Get-RemoteDomain -ErrorAction SilentlyContinue | Select-Object DomainName, AutoReplyEnabled, AutoForwardEnabled, AllowedOOFType, TNEFEnabled)
    if ($rd) { Export-CsvSafe -Data $rd -Name 'RemoteDomains.csv' }
    $orgRel = @(Get-OrganizationRelationship -ErrorAction SilentlyContinue | Select-Object Name, DomainNames, FreeBusyAccessEnabled, MailboxMoveEnabled, Enabled)
    if ($orgRel) { Export-CsvSafe -Data $orgRel -Name 'OrganizationRelationships.csv' }
    $migEp = @(Get-MigrationEndpoint -ErrorAction SilentlyContinue | Select-Object Identity, EndpointType, RemoteServer, ExchangeRemoteMoveAutodiscoverEmailAddress)
    if ($migEp) { Export-CsvSafe -Data $migEp -Name 'MigrationEndpoints.csv' }

    try {
        $orgConfig = Get-OrganizationConfig -ErrorAction Stop
        $script:Summary.metrics.publicFoldersEnabled = [bool]$orgConfig.PublicFoldersEnabled
        $script:Summary.metrics.orgAutoExpandingArchive = [bool]$orgConfig.AutoExpandingArchiveEnabled
        $pfMbx = @(Get-Mailbox -PublicFolder -ErrorAction SilentlyContinue)
        if ($pfMbx) { Export-CsvSafe -Data @($pfMbx | Select-Object DisplayName, PrimarySmtpAddress) -Name 'PublicFolderMailboxes.csv' }
    } catch {}

    try {
        # SchedulingMailbox = Bookings mailboxes (read-only detection for the readiness report)
        $bookings = @(Get-EXOMailbox -RecipientTypeDetails SchedulingMailbox -ResultSize Unlimited -ErrorAction SilentlyContinue |
            Select-Object DisplayName, PrimarySmtpAddress, RecipientTypeDetails)
        if ($bookings) { Export-CsvSafe -Data @($bookings) -Name 'BookingsMailboxes.csv' }
        $script:Summary.metrics.bookingsMailboxCount = $bookings.Count
    } catch { Write-Log "Bookings mailbox check failed: $($_.Exception.Message)" -Level WARN }

    try {
        # Customer Key indicator: an enabled Exchange DEP blocks nothing here but is reported
        # alongside the SharePoint DEP - Customer Key on the source blocks OneDrive/SPO moves.
        if (Get-Command Get-DataEncryptionPolicy -ErrorAction SilentlyContinue) {
            $dep = @(Get-DataEncryptionPolicy -ErrorAction SilentlyContinue | Select-Object Name, Identity, Enabled, State)
            if ($dep) {
                $rows = @($dep | ForEach-Object { [pscustomobject]@{ Service = 'Exchange'; Name = "$($_.Name)"; Enabled = "$($_.Enabled)"; State = "$($_.State)" } })
                $existing = Join-Path $attachDir 'CustomerKey.csv'
                if (Test-Path $existing) { $rows = @(Import-Csv $existing) + $rows }
                Export-CsvSafe -Data $rows -Name 'CustomerKey.csv'
                $script:Summary.metrics.customerKeyExchange = $true
            }
        }
    } catch { Write-Log "Get-DataEncryptionPolicy failed: $($_.Exception.Message)" -Level WARN }

    # Summary metrics
    $script:Summary.metrics.mailboxCount = $mbxRows.Count
    $mbxByType = @{}
    foreach ($t in ($mbxRows | Group-Object RecipientTypeDetails)) { $mbxByType[$t.Name] = $t.Count }
    $script:Summary.metrics.mailboxesByType = $mbxByType
    $script:Summary.metrics.totalMailboxGB = [math]::Round(($mbxRows | Measure-Object TotalItemSizeGB -Sum).Sum, 2)
    $script:Summary.metrics.totalArchiveGB = [math]::Round(($statRows | Measure-Object ArchiveItemSizeGB -Sum).Sum, 2)
    $script:Summary.metrics.archiveMailboxCount = @($mbxRows | Where-Object { $_.ArchiveStatus -eq 'Active' }).Count
    $script:Summary.metrics.autoExpandingArchiveCount = @($mbxRows | Where-Object AutoExpandingArchiveEnabled).Count
    $script:Summary.metrics.auxArchiveMailboxCount = @($mbxRows | Where-Object { $_.AuxArchiveCount -gt 0 }).Count
    $script:Summary.metrics.disabledArchiveCount = @($mbxRows | Where-Object { $_.DisabledArchiveGuid -and $_.DisabledArchiveGuid -notmatch '^0{8}-0{4}-0{4}-0{4}-0{12}$' -and $_.DisabledArchiveGuid -ne "$($_.ArchiveGuid)" }).Count
    $script:Summary.metrics.mailboxesWithHolds = $holdRows.Count
    $script:Summary.metrics.mailboxesOver50GB  = @($mbxRows | Where-Object IsLarge50GB).Count
    $script:Summary.metrics.mailboxesOver100GB = @($mbxRows | Where-Object IsLarge100GB).Count
    $script:Summary.metrics.sharedMailboxCount = @($mbxRows | Where-Object { $_.RecipientTypeDetails -in 'SharedMailbox','RoomMailbox','EquipmentMailbox' }).Count
    $script:Summary.metrics.externalForwardingCount = @($mbxRows | Where-Object { $_.ForwardingSmtpAddress -match '\S' }).Count
    $script:Summary.metrics.inboundConnectorCount  = $inConn.Count
    $script:Summary.metrics.outboundConnectorCount = $outConn.Count
    $script:Summary.metrics.transportRuleCount = $trules.Count
    $script:Summary.metrics.journalRuleCount   = $jrules.Count
    $script:Summary.metrics.distributionGroupCount = $allDg.Count
    $script:Summary.metrics.mailUserCount = @($mailUsers).Count

    # Organization-wide Outlook/Office add-ins (admin-deployed)
    # https://learn.microsoft.com/en-us/powershell/module/exchange/get-app
    Invoke-Collector -Name 'OutlookAddins' -ScriptBlock {
    if (-not (Test-ExoCmdlet -Name 'Get-App')) { return }
    try {
        $oapps = @(Get-App -OrganizationApp -ErrorAction Stop)
        $oaRows = foreach ($a in $oapps) {
            [pscustomobject]@{
                DisplayName         = "$($a.DisplayName)"
                AppVersion          = "$($a.AppVersion)"
                Enabled             = "$($a.Enabled)"
                ProviderName        = "$($a.ProviderName)"
                DefaultStateForUser = "$($a.DefaultStateForUser)"
                ProvidedTo          = "$($a.ProvidedTo)"
                UserList            = (@($a.UserList) -join '; ')
            }
        }
        if ($oaRows.Count -gt 0) { Export-CsvSafe -Data $oaRows -Name 'OutlookAddins.csv' }
        $script:Summary.metrics.outlookAddinCount = $oaRows.Count
    } catch {
        Write-Log "Get-App -OrganizationApp failed: $($_.Exception.Message)" -Level WARN
    }
    }

    # Inactive + soft-deleted mailboxes - cross-tenant tools do NOT move these
    Invoke-Collector -Name 'InactiveMailboxes' -ScriptBlock {
    if (-not (Test-ExoCmdlet -Name 'Get-EXOMailbox')) { return }
    try {
        $im = @(Get-EXOMailbox -InactiveMailboxOnly -ResultSize Unlimited -ErrorAction Stop)
        $imRows = foreach ($m in $im) {
            [pscustomobject]@{
                DisplayName        = "$($m.DisplayName)"
                PrimarySmtpAddress = "$($m.PrimarySmtpAddress)"
                ExchangeGuid       = "$($m.ExchangeGuid)"
                WhenSoftDeleted    = "$($m.WhenSoftDeleted)"
                LitigationHoldEnabled = $m.LitigationHoldEnabled
            }
        }
        if ($imRows.Count -gt 0) { Export-CsvSafe -Data $imRows -Name 'InactiveMailboxes.csv' }
        $script:Summary.metrics.inactiveMailboxCount = $imRows.Count
    } catch { Write-Log "Inactive mailboxes failed: $($_.Exception.Message)" -Level WARN }
    }
    Invoke-Collector -Name 'SoftDeletedMailboxes' -ScriptBlock {
    if (-not (Test-ExoCmdlet -Name 'Get-EXOMailbox')) { return }
    try {
        $sd = @(Get-EXOMailbox -SoftDeletedMailbox -ResultSize Unlimited -ErrorAction Stop)
        $sdRows = foreach ($m in $sd) {
            [pscustomobject]@{
                DisplayName        = "$($m.DisplayName)"
                PrimarySmtpAddress = "$($m.PrimarySmtpAddress)"
                ExchangeGuid       = "$($m.ExchangeGuid)"
                WhenSoftDeleted    = "$($m.WhenSoftDeleted)"
            }
        }
        if ($sdRows.Count -gt 0) { Export-CsvSafe -Data $sdRows -Name 'SoftDeletedMailboxes.csv' }
        $script:Summary.metrics.softDeletedMailboxCount = $sdRows.Count
    } catch { Write-Log "Soft-deleted mailboxes failed: $($_.Exception.Message)" -Level WARN }
    }

    # Dynamic distribution groups with their recipient filters
    Invoke-Collector -Name 'DynamicDistributionGroups' -ScriptBlock {
    if (-not (Test-ExoCmdlet -Name 'Get-DynamicDistributionGroup')) { return }
    try {
        $ddg = @(Get-DynamicDistributionGroup -ResultSize Unlimited -ErrorAction Stop)
        $ddgRows = foreach ($g in $ddg) {
            $mc = $null
            try { $mc = @(Get-DynamicDistributionGroupMember -Identity $g.Identity -ResultSize Unlimited -ErrorAction Stop).Count } catch {}
            [pscustomobject]@{
                Name               = "$($g.DisplayName)"
                Alias              = "$($g.Alias)"
                PrimarySmtpAddress = "$($g.PrimarySmtpAddress)"
                RecipientFilter    = "$($g.RecipientFilter)"
                IncludedRecipients = "$($g.IncludedRecipients)"
                ManagedBy          = (@($g.ManagedBy) -join '; ')
                MemberCount        = $mc
            }
        }
        if ($ddgRows.Count -gt 0) { Export-CsvSafe -Data $ddgRows -Name 'DynamicDistributionGroups.csv' }
        $script:Summary.metrics.dynamicDistributionGroupCount = $ddgRows.Count
    } catch { Write-Log "Dynamic distribution groups failed: $($_.Exception.Message)" -Level WARN }
    }

    # Per-DL owner addresses + member count (Advanced). Deep also emits one row
    # per member (MemberUPN). Full member lists are only for -Level Deep.
    Invoke-Collector -Name 'DistributionGroupMembers' -ScriptBlock {
    if (-not (Test-ExoCmdlet -Name 'Get-DistributionGroupMember')) { return }
    $dgmRows = [System.Collections.Generic.List[object]]::new()
    $dgmFailed = 0
    $dlGroups = @(Get-DistributionGroup -ResultSize Unlimited)
    # Display names are not unique - -Identity 'IT-avdelningen' fails with
    # 'matches multiple entries' when two DLs share a name. Use the Guid.
    $dupNames = @(Get-DuplicateDisplayNames -DisplayNames @($dlGroups | ForEach-Object { "$($_.DisplayName)" }))
    $script:Summary.metrics.duplicateDistributionGroupNames = $dupNames.Count
    if ($dupNames.Count -gt 0) { Write-Log "Duplicate distribution group display names: $($dupNames -join ', ')" -Level WARN }
    foreach ($dg in $dlGroups) {
        $dgId = if ($dg.Guid) { "$($dg.Guid)" } elseif ($dg.ExternalDirectoryObjectId) { "$($dg.ExternalDirectoryObjectId)" } else { "$($dg.PrimarySmtpAddress)" }
        try {
            $owners = @()
            foreach ($o in @($dg.ManagedBy)) {
                try { $r = Get-Recipient -Identity "$o" -ErrorAction Stop; $owners += "$($r.PrimarySmtpAddress)" } catch { $owners += "$o" }
            }
            $members = @(Get-DistributionGroupMember -Identity $dgId -ResultSize Unlimited -ErrorAction Stop)
            $dgmRows.Add([pscustomobject]@{
                Group       = "$($dg.DisplayName)"
                PrimarySmtpAddress = "$($dg.PrimarySmtpAddress)"
                MemberCount = $members.Count
                Owners      = ($owners -join '; ')
                MemberUPN   = ''
                MemberType  = ''
            })
            if ($Level -eq 'Deep') {
                foreach ($mm in $members) {
                    $dgmRows.Add([pscustomobject]@{
                        Group       = "$($dg.DisplayName)"
                        PrimarySmtpAddress = "$($dg.PrimarySmtpAddress)"
                        MemberCount = ''
                        Owners      = ''
                        MemberUPN   = "$($mm.PrimarySmtpAddress)"
                        MemberType  = "$($mm.RecipientTypeDetails)"
                    })
                }
            }
        } catch {
            $dgmFailed++
        }
    }
    if ($dgmFailed -gt 0) { Write-Log "Members for $dgmFailed of $($dlGroups.Count) distribution groups failed." -Level WARN }
    if ($dgmRows.Count -gt 0) { Export-CsvSafe -Data $dgmRows.ToArray() -Name 'DistributionGroupMembers.csv' }
    }

    # Calendar processing for room/equipment mailboxes
    Invoke-Collector -Name 'CalendarProcessing' -ScriptBlock {
    if (-not (Test-ExoCmdlet -Name 'Get-CalendarProcessing')) { return }
    $rooms = @($mailboxes | Where-Object { "$($_.RecipientTypeDetails)" -in 'RoomMailbox','EquipmentMailbox' })
    $cpRows = [System.Collections.Generic.List[object]]::new()
    $cpFailed = 0
    foreach ($rm in $rooms) {
        try {
            $cp = Get-CalendarProcessing -Identity $rm.ExchangeGuid.Guid -ErrorAction Stop
            $cpRows.Add([pscustomobject]@{
                Mailbox                 = "$($rm.PrimarySmtpAddress)"
                RecipientTypeDetails    = "$($rm.RecipientTypeDetails)"
                AutomateProcessing      = "$($cp.AutomateProcessing)"
                AllowConflicts          = $cp.AllowConflicts
                BookingWindowInDays     = $cp.BookingWindowInDays
                MaximumDurationInMinutes= $cp.MaximumDurationInMinutes
                AllowRecurringMeetings  = $cp.AllowRecurringMeetings
                ResourceDelegates       = (@($cp.ResourceDelegates) -join '; ')
                BookInPolicy            = (@($cp.BookInPolicy) -join '; ')
                RequestInPolicy         = (@($cp.RequestInPolicy) -join '; ')
            })
        } catch { $cpFailed++ }
    }
    if ($cpFailed -gt 0) { Write-Log "Get-CalendarProcessing failed for $cpFailed of $($rooms.Count) room/equipment mailboxes." -Level WARN }
    if ($cpRows.Count -gt 0) { Export-CsvSafe -Data $cpRows.ToArray() -Name 'CalendarProcessing.csv' }
    }

    # Calendar folder permissions (Deep - per-mailbox Get-MailboxFolderPermission)
    Invoke-Collector -Name 'CalendarPermissions' -ScriptBlock {
    if (-not (Test-ExoCmdlet -Name 'Get-MailboxFolderPermission')) { return }
    $calMbx = @($mailboxes | Where-Object { "$($_.RecipientTypeDetails)" -in 'RoomMailbox','EquipmentMailbox','SharedMailbox','UserMailbox' })
    $cpmRows = [System.Collections.Generic.List[object]]::new()
    $ci = 0
    foreach ($cm in $calMbx) {
        $ci++
        if (($ci % 100) -eq 0) { Write-Log "  CalendarPermissions $ci/$($calMbx.Count)" }
        try {
            foreach ($p in @(Get-MailboxFolderPermission -Identity "$($cm.ExchangeGuid.Guid):\Calendar" -ErrorAction Stop)) {
                $cpmRows.Add([pscustomobject]@{
                    Mailbox      = "$($cm.UserPrincipalName)"
                    User         = "$($p.User)"
                    AccessRights = (@($p.AccessRights) -join '; ')
                })
            }
        } catch {}
    }
    if ($cpmRows.Count -gt 0) { Export-CsvSafe -Data $cpmRows.ToArray() -Name 'CalendarPermissions.csv' }
    }

    # Inbox rules that forward/redirect outside the mailbox (Deep; target
    # DOMAINS + rule count only - never rule bodies or full addresses)
    Invoke-Collector -Name 'InboxRuleForwarding' -ScriptBlock {
    if (-not (Test-ExoCmdlet -Name 'Get-InboxRule')) { return }
    $irRows = [System.Collections.Generic.List[object]]::new()
    $ii = 0
    foreach ($im in $mailboxes) {
        $ii++
        if (($ii % 100) -eq 0) { Write-Log "  InboxRules $ii/$($mailboxes.Count)" }
        try {
            $rules = @(Get-InboxRule -Mailbox $im.ExchangeGuid.Guid -ErrorAction Stop)
            foreach ($row in @(ConvertTo-InboxRuleForwarding -Mailbox "$($im.UserPrincipalName)" -Rules $rules)) { $irRows.Add($row) }
        } catch {}
    }
    if ($irRows.Count -gt 0) { Export-CsvSafe -Data $irRows.ToArray() -Name 'InboxRuleForwarding.csv' }
    $script:Summary.metrics.inboxRuleForwardingCount = $irRows.Count
    }

    # Sharing policies + address-list objects (cheap org-level queries)
    Invoke-Collector -Name 'SharingPolicies' -ScriptBlock {
    if (-not (Test-ExoCmdlet -Name 'Get-SharingPolicy' -RoleHint 'sharing-policy cmdlets missing')) { return }
    try {
        $sh = @(Get-SharingPolicy -ErrorAction Stop | Select-Object Name, Enabled, Default, Domains)
        if ($sh) { Export-CsvSafe -Data @($sh | ForEach-Object { [pscustomobject]@{ Name = "$($_.Name)"; Enabled = $_.Enabled; Default = $_.Default; Domains = (@($_.Domains) -join '; ') } }) -Name 'SharingPolicies.csv' }
    } catch { Write-Log "Get-SharingPolicy failed: $($_.Exception.Message)" -Level WARN }
    }
    Invoke-Collector -Name 'AddressLists' -ScriptBlock {
    # Get-AddressList needs the Address Lists management role, which is not in
    # Organization Management by default - the cmdlet is absent otherwise.
    # https://learn.microsoft.com/en-us/exchange/address-books/address-lists/address-lists
    if (-not (Test-ExoCmdlet -Name 'Get-AddressList' -RoleHint 'Address Lists role not assigned (not in Organization Management by default)')) { return }
    try {
        $alRows = @()
        $alRows += @(Get-AddressList -ErrorAction Stop | ForEach-Object { [pscustomobject]@{ Type = 'AddressList'; Name = "$($_.Name)"; RecipientFilter = "$($_.RecipientFilter)"; IsDefault = $false } })
        $alRows += @(Get-GlobalAddressList -ErrorAction Stop | ForEach-Object { [pscustomobject]@{ Type = 'GlobalAddressList'; Name = "$($_.Name)"; RecipientFilter = "$($_.RecipientFilter)"; IsDefault = $_.IsDefaultGlobalAddressList } })
        $alRows += @(Get-AddressBookPolicy -ErrorAction Stop | ForEach-Object { [pscustomobject]@{ Type = 'AddressBookPolicy'; Name = "$($_.Name)"; RecipientFilter = "$($_.GlobalAddressList)"; IsDefault = $false } })
        $alRows += @(Get-OfflineAddressBook -ErrorAction Stop | ForEach-Object { [pscustomobject]@{ Type = 'OfflineAddressBook'; Name = "$($_.Name)"; RecipientFilter = (@($_.AddressLists) -join '; '); IsDefault = $_.IsDefault } })
        if ($alRows.Count -gt 0) { Export-CsvSafe -Data $alRows -Name 'AddressLists.csv' }
    } catch { Write-Log "Address lists failed: $($_.Exception.Message)" -Level WARN }
    }

    # Exchange MRM retention tags + policies (distinct from Purview retention)
    Invoke-Collector -Name 'MrmRetention' -ScriptBlock {
    if (-not (Test-ExoCmdlet -Name 'Get-RetentionPolicyTag' -RoleHint 'MRM retention cmdlets missing')) { return }
    try {
        $tags = @(Get-RetentionPolicyTag -ErrorAction Stop | Select-Object Name, Type, AgeLimitForRetention, RetentionAction, RetentionEnabled, Description)
        if ($tags) { Export-CsvSafe -Data $tags -Name 'RetentionPolicyTags.csv' }
        $pols = @(Get-RetentionPolicy -ErrorAction Stop | ForEach-Object {
            [pscustomobject]@{ Name = "$($_.Name)"; Tags = (@($_.RetentionPolicyTagLinks) -join '; ') }
        })
        if ($pols) { Export-CsvSafe -Data $pols -Name 'MrmRetentionPolicies.csv' }
    } catch { Write-Log "MRM retention failed: $($_.Exception.Message)" -Level WARN }
    }

    # Application access policies (EWS application scoping) + EXO service
    # principals and their management-role assignments
    Invoke-Collector -Name 'ApplicationAccessPolicies' -ScriptBlock {
    if (-not (Test-ExoCmdlet -Name 'Get-ApplicationAccessPolicy' -RoleHint 'application access policy cmdlets missing')) { return }
    try {
        $aap = @(Get-ApplicationAccessPolicy -ErrorAction Stop | ForEach-Object {
            [pscustomobject]@{ AppID = "$($_.AppID)"; Description = "$($_.Description)"; AccessRight = "$($_.AccessRight)"; ScopeName = "$($_.ScopeName)"; ScopeIdentity = "$($_.ScopeIdentity)" }
        })
        if ($aap) { Export-CsvSafe -Data $aap -Name 'ApplicationAccessPolicies.csv' }
    } catch {
        # "couldn't be found on ...\*" = the tenant simply has no policies -> NotInUse
        if ("$($_.Exception.Message)" -notmatch "couldn't be found|ManagementObjectNotFound") {
            Write-Log "Get-ApplicationAccessPolicy failed: $($_.Exception.Message)" -Level WARN
        }
    }
    }
    Invoke-Collector -Name 'ServicePrincipalRoleAssignments' -ScriptBlock {
    if (-not (Test-ExoCmdlet -Name 'Get-ServicePrincipal' -RoleHint 'service-principal cmdlets missing')) { return }
    try {
        $exoSps = @(Get-ServicePrincipal -ErrorAction Stop)
        $raRows = [System.Collections.Generic.List[object]]::new()
        foreach ($esp in $exoSps) {
            try {
                foreach ($ra in @(Get-ManagementRoleAssignment -RoleAssignee "$($esp.Identity)" -ErrorAction Stop)) {
                    $raRows.Add([pscustomobject]@{
                        ServicePrincipal = "$($esp.DisplayName)"
                        AppId            = "$($esp.AppId)"
                        Role             = "$($ra.Role)"
                        RoleAssigneeType = "$($ra.RoleAssigneeType)"
                        AssignmentMethod = "$($ra.AssignmentMethod)"
                    })
                }
            } catch {}
        }
        if ($raRows.Count -gt 0) { Export-CsvSafe -Data $raRows.ToArray() -Name 'ServicePrincipalRoleAssignments.csv' }
    } catch { Write-Log "EXO service principals failed: $($_.Exception.Message)" -Level WARN }
    }

    # Hybrid indicators: Intra-Organization connectors + hybrid config presence
    Invoke-Collector -Name 'HybridIndicators' -ScriptBlock {
    $hyRows = [System.Collections.Generic.List[object]]::new()
    if (-not (Test-ExoCmdlet -Name 'Get-IntraOrganizationConnector' -RoleHint 'federation cmdlets missing')) { return }
    try {
        foreach ($ioc in @(Get-IntraOrganizationConnector -ErrorAction Stop)) {
            $hyRows.Add([pscustomobject]@{ Type = 'IntraOrganizationConnector'; Name = "$($ioc.Name)"; Enabled = $ioc.Enabled; TargetAddressDomains = (@($ioc.TargetAddressDomains) -join '; '); DiscoveryEndpoint = "$($ioc.DiscoveryEndpoint)" })
        }
    } catch { Write-Log "Get-IntraOrganizationConnector failed: $($_.Exception.Message)" -Level WARN }
    try {
        if (Get-Command Get-HybridConfiguration -ErrorAction SilentlyContinue) {
            foreach ($hc in @(Get-HybridConfiguration -ErrorAction Stop)) {
                $hyRows.Add([pscustomobject]@{ Type = 'HybridConfiguration'; Name = "$($hc.Name)"; Enabled = ''; TargetAddressDomains = (@($hc.Domains) -join '; '); DiscoveryEndpoint = "$($hc.ClientAccessServers)" })
            }
        }
    } catch {}
    if ($hyRows.Count -gt 0) { Export-CsvSafe -Data $hyRows.ToArray() -Name 'HybridIndicators.csv' }
    }
}

function Invoke-Purview {
    if (-not $script:IppsConnected) {
        if (-not (Test-GraphSession)) { throw "IPPS not connected and this process has no Graph session - rerun this section in the Graph process" }
        # Graph fallback: eDiscovery cases and legal holds (v1.0, requires eDiscovery.Read.All)
        Write-Log "Purview: IPPS not connected - fetching eDiscovery data via Graph."
        try {
            $cases = Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/security/cases/ediscoveryCases?$select=id,displayName,status,createdDateTime,description&$top=999'
            $caseRows = @($cases | ForEach-Object {
                [pscustomobject]@{ Id=$_.id; Name=$_.displayName; Status="$($_.status)"; CreatedDateTime=$_.createdDateTime; Description=$_.description; Source='Graph-fallback' }
            })
            if ($caseRows) { Export-CsvSafe -Data $caseRows -Name 'EDiscoveryCases.csv' }
            $holdRows = [System.Collections.Generic.List[object]]::new()
            foreach ($c in $cases) {
                try {
                    foreach ($h in (Get-GraphAll -Uri "https://graph.microsoft.com/v1.0/security/cases/ediscoveryCases/$($c.id)/legalHolds?`$select=id,displayName,status,isEnabled,createdDateTime")) {
                        $holdRows.Add([pscustomobject]@{ CaseName=$c.displayName; CaseStatus="$($c.status)"; HoldId=$h.id; HoldName=$h.displayName; Enabled=$h.isEnabled; Status="$($h.status)"; CreatedDateTime=$h.createdDateTime; Source='Graph-fallback' })
                    }
                } catch { Write-Log "legalHolds for case '$($c.displayName)' failed: $($_.Exception.Message)" -Level WARN }
            }
            if ($holdRows.Count -gt 0) { Export-CsvSafe -Data $holdRows.ToArray() -Name 'EDiscoveryHolds.csv' }
            $script:Summary.metrics.complianceCaseCount = $caseRows.Count
            $script:Summary.metrics.ediscoveryHoldCount = $holdRows.Count
            $script:Summary.metrics.fallbackUsed = $true
            $script:Summary.skippedSections['RetentionPolicies'] = 'Not available via Graph fallback (requires an IPPS connection)'
        } catch {
            Write-Log "eDiscovery via Graph failed (403?): $($_.Exception.Message)" -Level ERROR
            $script:Summary.failedSections['Purview'] = "IPPS not connected and Graph fallback failed: $($_.Exception.Message)"
        }
        return
    }
    $policies = @(Get-RetentionCompliancePolicy -DistributionDetail -ErrorAction SilentlyContinue |
        Select-Object Name, Enabled, Mode, ExchangeLocation, SharePointLocation, OneDriveLocation,
                      TeamsChannelLocation, TeamsChatLocation, ModernGroupLocation, AdaptiveScopeLocation)
    if ($policies) { Export-CsvSafe -Data $policies -Name 'RetentionPolicies.csv' }

    # Adaptive scopes - needed to flag retention policies whose OneDrive scope
    # cannot be resolved to static locations (see Get-OneDriveHoldStatus).
    Invoke-Collector -Name 'AdaptiveScopes' -ScriptBlock {
        if (Test-ExoCmdlet -Name 'Get-AdaptiveScope' -RoleHint 'Get-AdaptiveScope not in session - requires the Security & Compliance (IPPS) connection and a compliance role that can read adaptive scopes') {
            $scopes = @(Get-AdaptiveScope -ErrorAction SilentlyContinue |
                Select-Object Name, LocationType, FilterConditions, RawQuery)
            $script:CollectorRows += $scopes.Count
            if ($scopes) { Export-CsvSafe -Data $scopes -Name 'AdaptiveScopes.csv' }
        }
    }

    $rules = @(Get-RetentionComplianceRule -ErrorAction SilentlyContinue |
        Select-Object Name, Policy, RetentionDuration, RetentionComplianceAction, ApplyComplianceTag)
    if ($rules) { Export-CsvSafe -Data $rules -Name 'RetentionRules.csv' }

    $cases = @(Get-ComplianceCase -ErrorAction SilentlyContinue | Select-Object Identity, Name, Status, CaseType)
    $holdRows = [System.Collections.Generic.List[object]]::new()
    foreach ($c in $cases) {
        try {
            foreach ($h in (Get-CaseHoldPolicy -Case $c.Identity -ErrorAction SilentlyContinue)) {
                $holdRows.Add([pscustomobject]@{
                    CaseName          = $c.Name
                    CaseStatus        = $c.Status
                    HoldPolicyName    = $h.Name
                    Enabled           = $h.Enabled
                    ExchangeLocation  = ($h.ExchangeLocation -join '; ')
                    SharePointLocation= ($h.SharePointLocation -join '; ')
                })
            }
        } catch {}
    }
    if ($cases)    { Export-CsvSafe -Data $cases -Name 'ComplianceCases.csv' }
    if ($holdRows.Count -gt 0) { Export-CsvSafe -Data $holdRows.ToArray() -Name 'CaseHoldPolicies.csv' }

    # EncryptionType/LabelActions flag labels with user-defined permissions - these block site moves.
    $labels = @(Get-Label -ErrorAction SilentlyContinue | Select-Object DisplayName, Name, Priority, IsValid, EncryptionType, LabelActions)
    if ($labels) { Export-CsvSafe -Data $labels -Name 'SensitivityLabels.csv' }

    $dlp = @(Get-DlpCompliancePolicy -ErrorAction SilentlyContinue | Select-Object Name, Enabled, Mode, ExchangeLocation, SharePointLocation, OneDriveLocation, TeamsLocation)
    if ($dlp) { Export-CsvSafe -Data $dlp -Name 'DlpPolicies.csv' }

    $script:Summary.metrics.retentionPolicyCount = $policies.Count
    $script:Summary.metrics.complianceCaseCount  = $cases.Count
    $script:Summary.metrics.ediscoveryHoldCount  = $holdRows.Count
    $script:Summary.metrics.dlpPolicyCount       = $dlp.Count
}

function Invoke-OneDrive {
    if (-not $script:SpoAvailable) {
        if (-not (Test-GraphSession)) { throw "SPO admin unavailable and this process has no Graph session - rerun this section in the Graph process" }
        Invoke-OneDriveFallback
        return
    }
    try {
        $sites = @(Get-SPOSite -IncludePersonalSite $true -Limit All -Filter "Url -like '-my.sharepoint.com/personal/'" -ErrorAction Stop |
            Select-Object Url, Owner, Title, StorageUsageCurrent, StorageQuota, LastContentModifiedDate, LockState, SharingCapability, Status)
        $rows = foreach ($s in $sites) {
            [pscustomobject]@{
                Url                    = $s.Url
                Owner                  = $s.Owner
                Title                  = $s.Title
                StorageUsageGB         = [math]::Round($s.StorageUsageCurrent / 1KB, 2)
                StorageUsageMB         = $s.StorageUsageCurrent
                StorageQuotaGB         = [math]::Round($s.StorageQuota / 1KB, 0)
                LastContentModifiedDate= $s.LastContentModifiedDate
                LockState              = "$($s.LockState)"
                SharingCapability      = "$($s.SharingCapability)"
                Status                 = "$($s.Status)"
                Source                 = 'SPO'
            }
        }
        Export-CsvSafe -Data $rows -Name 'OneDrive.csv'
        $script:Summary.metrics.spoDataSource = 'SPO'
        $script:Summary.metrics.oneDriveCount = $rows.Count
        $script:Summary.metrics.oneDriveTotalGB = [math]::Round(($rows | Measure-Object StorageUsageGB -Sum).Sum, 2)
    } catch {
        Write-Log "Get-SPOSite failed ($($_.Exception.Message)) - falling back to Graph report." -Level WARN
        $script:SpoAvailable = $false
        if (-not (Test-GraphSession)) { throw }
        Invoke-OneDriveFallback
    }

    if ($script:Summary.metrics.spoDataSource -ne 'SPO') { return }
    # OneDriveUsage.csv + oneDriveFileCount are collected by the Usage section in the
    # Graph child process - this function runs in the SharePoint child (no Graph).
}

function Invoke-SharePoint {
    if (-not $script:SpoAvailable) {
        if (-not (Test-GraphSession)) { throw "SPO admin unavailable and this process has no Graph session - rerun this section in the Graph process" }
        Invoke-SharePointFallback
        return
    }
    try {
        $sites = @(Get-SPOSite -Limit All -ErrorAction Stop |
            Where-Object { $_.Url -notmatch '-my\.sharepoint\.com/personal/' } |
            Select-Object Url, Owner, Title, Template, StorageUsageCurrent, StorageQuota,
                          LastContentModifiedDate, LockState, SharingCapability, GroupId,
                          IsTeamsConnected, IsTeamsChannelConnected, Status, HubSiteId)
        $rows = foreach ($s in $sites) {
            [pscustomobject]@{
                Url                     = $s.Url
                Owner                   = $s.Owner
                Title                   = $s.Title
                Template                = $s.Template
                SiteType                = Get-SiteType -Template $s.Template -IsTeamsConnected $s.IsTeamsConnected -IsTeamsChannelConnected $s.IsTeamsChannelConnected
                HubSiteId               = "$($s.HubSiteId)"
                StorageUsageGB          = [math]::Round($s.StorageUsageCurrent / 1KB, 2)
                StorageQuotaGB          = [math]::Round($s.StorageQuota / 1KB, 0)
                LastContentModifiedDate = $s.LastContentModifiedDate
                LockState               = "$($s.LockState)"
                SharingCapability       = "$($s.SharingCapability)"
                GroupId                 = $s.GroupId
                IsTeamsConnected        = $s.IsTeamsConnected
                IsTeamsChannelConnected = $s.IsTeamsChannelConnected
                Status                  = "$($s.Status)"
                Source                  = 'SPO'
            }
        }
        Export-CsvSafe -Data $rows -Name 'SharePointSites.csv'
        $script:Summary.metrics.spoDataSource = 'SPO'
        $script:Summary.metrics.sharePointSiteCount = $rows.Count
        $script:Summary.metrics.sharePointTotalGB   = [math]::Round(($rows | Measure-Object StorageUsageGB -Sum).Sum, 2)
    } catch {
        Write-Log "Get-SPOSite failed ($($_.Exception.Message)) - falling back to Graph report." -Level WARN
        $script:SpoAvailable = $false
        if (-not (Test-GraphSession)) { throw }
        Invoke-SharePointFallback
        return
    }

    try {
        $tenant = Get-SPOTenant -ErrorAction Stop
        $tRow = [pscustomobject]@{
            SharingCapability        = "$($tenant.SharingCapability)"
            OneDriveSharingCapability= "$($tenant.OneDriveSharingCapability)"
            DefaultSharingLinkType   = "$($tenant.DefaultSharingLinkType)"
            ConditionalAccessPolicy  = "$($tenant.ConditionalAccessPolicy)"
            SharingAllowedDomainList = ($tenant.SharingAllowedDomainList -join '; ')
            SharingBlockedDomainList = ($tenant.SharingBlockedDomainList -join '; ')
            ShowEveryoneClaim        = $tenant.ShowEveryoneClaim
            PreventExternalUsersFromResharing = $tenant.PreventExternalUsersFromResharing
        }
        Export-CsvSafe -Data @($tRow) -Name 'SharePointTenant.csv'
        $script:Summary.metrics.spoSharingCapability = "$($tenant.SharingCapability)"
    } catch {
        Write-Log "Get-SPOTenant failed: $($_.Exception.Message)" -Level WARN
    }

    try {
        $ext = @(Get-SPOExternalUser -PageSize 50 -Position 0 -ErrorAction Stop)
        $pos = 50
        while ($ext.Count -eq $pos -and $pos -lt 5000) {
            $more = @(Get-SPOExternalUser -PageSize 50 -Position $pos -ErrorAction Stop)
            if ($more.Count -eq 0) { break }
            $ext += $more
            $pos += 50
        }
        $extRows = @($ext | Select-Object DisplayName, Email, AcceptedAs, WhenCreated, InvitedBy)
        if ($extRows) { Export-CsvSafe -Data $extRows -Name 'ExternalUsers.csv' }
        $script:Summary.metrics.externalUserCount = $extRows.Count
    } catch {
        Write-Log "Get-SPOExternalUser is not supported or failed: $($_.Exception.Message)" -Level WARN
    }

    try {
        # Customer Key on the source tenant blocks cross-tenant OneDrive/SharePoint moves.
        if (Get-Command Get-SPODataEncryptionPolicy -ErrorAction SilentlyContinue) {
            $dep = @(Get-SPODataEncryptionPolicy -ErrorAction SilentlyContinue)
            if ($dep) {
                $rows = @($dep | ForEach-Object { [pscustomobject]@{ Service = 'SharePoint/OneDrive'; Name = "$($_.Name)"; Enabled = "$($_.Enabled)"; State = "$($_.State)" } })
                $existing = Join-Path $attachDir 'CustomerKey.csv'
                if (Test-Path $existing) { $rows = @(Import-Csv $existing) + $rows }
                Export-CsvSafe -Data $rows -Name 'CustomerKey.csv'
                $script:Summary.metrics.customerKeySharePoint = $true
            }
        } else {
            Write-Log "Get-SPODataEncryptionPolicy not available in the installed SPO module - Customer Key not checked." -Level WARN
        }
    } catch { Write-Log "Get-SPODataEncryptionPolicy failed: $($_.Exception.Message)" -Level WARN }

    # Tenant app catalog apps (installed apps incl. SharePoint add-ins/SPFx)
    # https://learn.microsoft.com/en-us/powershell/module/microsoft.online.sharepoint.powershell/get-spoappinfo
    Invoke-Collector -Name 'SharePointAppCatalog' -ScriptBlock {
    try {
        $appInfo = @(Get-SPOAppInfo -Name ' ' -ErrorAction Stop)
        $acRows = foreach ($ai in $appInfo) {
            [pscustomobject]@{
                Name      = "$($ai.Name)"
                ProductId = "$($ai.ProductId)"
                Source    = "$($ai.Source)"
            }
        }
        if ($acRows.Count -gt 0) { Export-CsvSafe -Data $acRows -Name 'SharePointAppCatalog.csv' }
        $script:Summary.metrics.sharePointAppCatalogCount = $acRows.Count
    } catch {
        Write-Log "Get-SPOAppInfo failed: $($_.Exception.Message)" -Level WARN
    }
    }

    # Hub sites (Get-SPOHubSite) + association via HubSiteId on SharePointSites.csv
    # https://learn.microsoft.com/en-us/powershell/module/microsoft.online.sharepoint.powershell/get-spohubsite
    Invoke-Collector -Name 'HubSites' -ScriptBlock {
    try {
        $hubs = @(Get-SPOHubSite -ErrorAction Stop)
        $hubById = @{}
        foreach ($h in $hubs) { $hubById["$($h.ID)"] = $h }
        $hubRows = foreach ($h in $hubs) {
            $assoc = @($sites | Where-Object { "$($_.HubSiteId)" -eq "$($h.ID)" -and "$($_.HubSiteId)" -notin '','00000000-0000-0000-0000-000000000000' }).Count
            [pscustomobject]@{
                HubSiteId     = "$($h.ID)"
                Title         = "$($h.Title)"
                SiteUrl       = "$($h.SiteUrl)"
                AssociatedSites = $assoc
            }
        }
        Export-CsvSafe -Data $hubRows -Name 'HubSites.csv'
        $script:Summary.metrics.hubSiteCount = $hubRows.Count
    } catch {
        Write-Log "Get-SPOHubSite failed: $($_.Exception.Message)" -Level WARN
    }
    }

    # Site collection administrators (Advanced - one Get-SPOUser call per site).
    # The signed-in account must be site collection admin on each site; denied
    # sites are aggregated into one summary WARN instead of one per site.
    Invoke-Collector -Name 'SiteAdmins' -ScriptBlock {
    $saRows = [System.Collections.Generic.List[object]]::new()
    $si = 0; $saDenied = 0; $saFailed = 0
    foreach ($s in $sites) {
        $si++
        if (($si % 100) -eq 0) { Write-Log "  SiteAdmins $si/$($sites.Count)" }
        try {
            foreach ($u in @(Get-SPOUser -Site $s.Url -Limit All -ErrorAction Stop | Where-Object { $_.IsSiteAdmin })) {
                $saRows.Add([pscustomobject]@{
                    SiteUrl   = $s.Url
                    AdminLogin = "$($u.LoginName)"
                    DisplayName = "$($u.DisplayName)"
                    IsGroup   = $u.IsGroup
                })
            }
        } catch {
            if ("$($_.Exception.Message)" -match 'denied|Forbidden|403') { $saDenied++ } else { $saFailed++ }
        }
    }
    if (($saDenied + $saFailed) -gt 0) {
        Write-Log "Site admins: $($saDenied + $saFailed) of $($sites.Count) sites could not be read ($saDenied denied, $saFailed failed) - the account must be site collection admin on each site, or grant the Sites.FullControl.All application permission and use app-only." -Level WARN
    }
    if ($sites.Count -gt 0 -and ($saDenied + $saFailed) -ge $sites.Count) {
        $script:CollectorStatusOverride = 'AccessDenied'
        $script:Summary.skippedSections['SiteAdmins'] = "Get-SPOUser denied on all $($sites.Count) sites - the account must be site collection admin on each site"
    }
    if ($saRows.Count -gt 0) { Export-CsvSafe -Data $saRows.ToArray() -Name 'SiteAdmins.csv' }
    }

    # Deleted OneDrives / personal sites (recoverable deleted site collections)
    # https://learn.microsoft.com/en-us/powershell/module/microsoft.online.sharepoint.powershell/get-spodeletedsite
    Invoke-Collector -Name 'DeletedOneDrives' -ScriptBlock {
    try {
        $del = @(Get-SPODeletedSite -IncludeOnlyPersonalSite -Limit All -ErrorAction Stop)
        $delRows = foreach ($d in $del) {
            [pscustomobject]@{
                Url              = "$($d.Url)"
                Owner            = "$($d.Owner)"
                Status           = "$($d.Status)"
                DeletionTime     = "$($d.DeletionTime)"
                StorageUsageMB   = $d.StorageUsageCurrent
                ArchiveStatus    = "$($d.ArchiveStatus)"
            }
        }
        if ($delRows.Count -gt 0) { Export-CsvSafe -Data $delRows -Name 'DeletedOneDrives.csv' }
        $script:Summary.metrics.deletedOneDriveCount = $delRows.Count
    } catch {
        Write-Log "Get-SPODeletedSite -IncludeOnlyPersonalSite failed: $($_.Exception.Message)" -Level WARN
    }
    }

    # Lists/libraries per site (Deep) via Graph sites/{id}/lists. The SharePoint
    # child has no Graph session - this only runs when the section executes in
    # the Graph process (fallback/guest mode) or on a resume where it can.
    # https://learn.microsoft.com/en-us/graph/api/site-list-lists
    Invoke-Collector -Name 'SiteLists' -ScriptBlock {
    if (-not (Test-GraphSession)) {
        $script:Summary.skippedSections['SiteLists'] = 'Requires a Graph session - the SharePoint child only has SPO. Collected when SharePoint runs in the Graph process (fallback mode).'
        return
    }
    $siteIds = @($sites | ForEach-Object { $_.Id } | Where-Object { $_ })
    if ($siteIds.Count -eq 0 -and (Test-Path (Join-Path $attachDir 'SharePointSites.csv'))) {
        $siteIds = @((Import-Csv (Join-Path $attachDir 'SharePointSites.csv')).SiteId | Where-Object { $_ })
    }
    $listRows = [System.Collections.Generic.List[object]]::new()
    $li = 0; $slFailed = 0
    foreach ($sid in $siteIds) {
        $li++
        if (($li % 100) -eq 0) { Write-Log "  SiteLists $li/$($siteIds.Count)" }
        try {
            foreach ($l in @(Get-GraphAll -Uri "https://graph.microsoft.com/v1.0/sites/$sid/lists?`$select=id,displayName,name,list,createdDateTime&`$top=999")) {
                $listRows.Add([pscustomobject]@{
                    SiteId       = $sid
                    ListId       = $l.id
                    ListName     = "$($l.displayName)"
                    Template     = "$($l.list.template)"
                    CreatedDateTime = $l.createdDateTime
                })
            }
        } catch {
            if (Test-GraphForbidden $_) { throw }
            $slFailed++
        }
    }
    if ($slFailed -gt 0) { Write-Log "List enumeration failed for $slFailed of $($siteIds.Count) sites." -Level WARN }
    if ($listRows.Count -gt 0) { Export-CsvSafe -Data $listRows.ToArray() -Name 'SiteLists.csv' }
    }
}

function Invoke-Teams {
    # Teams via Graph (groups with resourceProvisioningOptions=Team)
    $teamGroups = @(Get-GraphAll -Uri "https://graph.microsoft.com/v1.0/groups?`$filter=resourceProvisioningOptions/Any(x:x eq 'Team')&`$select=id,displayName,visibility&`$top=999")
    $teamRows = [System.Collections.Generic.List[object]]::new()
    $chanRows = [System.Collections.Generic.List[object]]::new()
    $privateCh = 0; $sharedCh = 0; $standardCh = 0
    foreach ($t in $teamGroups) {
        $team = $null
        try { $team = Invoke-MgGraphRequest -OutputType PSObject -Method GET -Uri "https://graph.microsoft.com/v1.0/teams/$($t.id)?`$select=id,displayName,visibility,isArchived" } catch {}
        $memberCount = $null; $ownerCount = $null; $guestCount = $null
        try { $memberCount = [int](Invoke-MgGraphRequest -Method GET -Uri "https://graph.microsoft.com/v1.0/groups/$($t.id)/transitiveMembers/`$count" -Headers @{ ConsistencyLevel = 'eventual' }) } catch {}
        try { $ownerCount  = [int](Invoke-MgGraphRequest -Method GET -Uri "https://graph.microsoft.com/v1.0/groups/$($t.id)/owners/`$count" -Headers @{ ConsistencyLevel = 'eventual' }) } catch {}
        try { $guestCount  = [int](Invoke-MgGraphRequest -Method GET -Uri "https://graph.microsoft.com/v1.0/teams/$($t.id)/members/`$count?`$filter=roles/any(r:r eq 'guest')" -Headers @{ ConsistencyLevel = 'eventual' }) } catch {}
        $std = 0; $priv = 0; $shrd = 0
        try {
            $channels = @(Get-GraphAll -Uri "https://graph.microsoft.com/v1.0/teams/$($t.id)/allChannels?`$select=id,displayName,membershipType")
            foreach ($ch in $channels) {
                switch ($ch.membershipType) {
                    'private'  { $priv++ ; $privateCh++ }
                    'shared'   { $shrd++ ; $sharedCh++ }
                    default    { $std++  ; $standardCh++ }
                }
                $chanRows.Add([pscustomobject]@{
                    TeamName       = $t.displayName
                    TeamId         = $t.id
                    ChannelName    = $ch.displayName
                    ChannelId      = $ch.id
                    MembershipType = $ch.membershipType
                })
            }
        } catch {
            Write-Log "Channels for team '$($t.displayName)' failed: $($_.Exception.Message)" -Level WARN
        }
        $teamRows.Add([pscustomobject]@{
            TeamId            = $t.id
            DisplayName       = $t.displayName
            Visibility        = if ($team) { $team.visibility } else { $t.visibility }
            IsArchived        = if ($team) { $team.isArchived } else { $null }
            MemberCount       = $memberCount
            OwnerCount        = $ownerCount
            GuestCount        = $guestCount
            StandardChannels  = $std
            PrivateChannels   = $priv
            SharedChannels    = $shrd
        })
    }
    Export-CsvSafe -Data $teamRows.ToArray() -Name 'Teams.csv'
    if ($chanRows.Count -gt 0) { Export-CsvSafe -Data $chanRows.ToArray() -Name 'TeamsChannels.csv' }
    $script:Summary.metrics.teamCount           = $teamRows.Count
    $script:Summary.metrics.standardChannelCount = $standardCh
    $script:Summary.metrics.privateChannelCount  = $privateCh
    $script:Summary.metrics.sharedChannelCount   = $sharedCh

    # Org-uploaded Teams apps in the tenant app catalog
    # https://learn.microsoft.com/en-us/graph/api/appcatalogs-list-teamsapps
    $catalogAppIds = @{}
    Invoke-Collector -Name 'TeamsCustomApps' -ScriptBlock {
    try {
        $cat = @(Get-GraphAll -Uri "https://graph.microsoft.com/v1.0/appCatalogs/teamsApps?`$filter=distributionMethod eq 'organization'&`$select=id,externalId,displayName,distributionMethod")
        $catRows = foreach ($a in $cat) {
            $catalogAppIds["$($a.id)"] = $true
            [pscustomobject]@{
                Id                 = $a.id
                ExternalId         = "$($a.externalId)"
                DisplayName        = $a.displayName
                DistributionMethod = "$($a.distributionMethod)"
            }
        }
        if ($catRows.Count -gt 0) { Export-CsvSafe -Data $catRows -Name 'TeamsCustomApps.csv' }
        $script:Summary.metrics.teamsCustomAppCount = $catRows.Count
    } catch {
        Write-Log "Teams app catalog failed: $($_.Exception.Message)" -Level WARN
        $script:Summary.skippedSections['TeamsApps'] = "Teams app catalog not collected: $($_.Exception.Message)"
    }
    }

    # Apps installed per team (all added apps incl. third-party store apps;
    # IsOrgCatalogApp marks the ones uploaded to the tenant catalog)
    # https://learn.microsoft.com/en-us/graph/api/team-list-installedapps
    Invoke-Collector -Name 'TeamsInstalledApps' -ScriptBlock {
    $instRows = [System.Collections.Generic.List[object]]::new()
    :team foreach ($t in $teamGroups) {
        try {
            $inst = @(Get-GraphAll -Uri "https://graph.microsoft.com/v1.0/teams/$($t.id)/installedApps?`$expand=teamsAppDefinition(`$select=displayName,teamsAppId)")
            foreach ($ia in $inst) {
                $def  = $ia.teamsAppDefinition
                $taid = if ($def) { "$($def.teamsAppId)" } else { '' }
                $instRows.Add([pscustomobject]@{
                    TeamName        = $t.displayName
                    TeamId          = $t.id
                    AppDisplayName  = if ($def) { "$($def.displayName)" } else { '' }
                    TeamsAppId      = $taid
                    InstallationId  = $ia.id
                    IsOrgCatalogApp = [bool]($taid -and $catalogAppIds[$taid])
                })
            }
        } catch {
            if (Test-GraphForbidden $_) {
                $script:Summary.skippedSections['TeamsInstalledApps'] = "Installed Teams apps not collected (403): $($_.Exception.Message)"
                Write-Log "Installed Teams apps not accessible (403) - remaining teams skipped." -Level WARN
                break team
            }
            Write-Log "Installed apps for team '$($t.displayName)' failed: $($_.Exception.Message)" -Level WARN
        }
    }
    if ($instRows.Count -gt 0) { Export-CsvSafe -Data $instRows.ToArray() -Name 'TeamsInstalledApps.csv' }
    $script:Summary.metrics.teamsInstalledAppCount = $instRows.Count
    }
}

function Get-ObjProp {
    # StrictMode-safe property reader for the PSCustomObjects the Power Platform
    # admin module returns (properties live under .Internal.properties.*).
    param([object]$Obj, [string]$Name)
    if ($null -eq $Obj) { return $null }
    if ($Obj -is [System.Collections.IDictionary]) {
        if ($Obj.Contains($Name)) { return $Obj[$Name] }
        return $null
    }
    if ($Obj.PSObject.Properties[$Name]) { return $Obj.$Name }
    return $null
}

function Invoke-PowerPlatform {
    # Power Platform inventory via Microsoft.PowerApps.Administration.PowerShell
    # (runs in its own child process - the module only works via
    # -UseWindowsPowerShell in PS7, like the SPO module).
    # https://learn.microsoft.com/en-us/powershell/module/microsoft.powerapps.administration.powershell/
    if (-not $script:PowerPlatformConnected) { throw 'Power Platform admin session not connected' }

    $envs = @(Get-AdminPowerAppEnvironment -ErrorAction Stop)
    $envRows = foreach ($e in $envs) {
        $eProps  = Get-ObjProp $e.Internal 'properties'
        $dvMeta  = Get-ObjProp $eProps 'linkedEnvironmentMetadata'
        $envName = if ($e.EnvironmentName) { "$($e.EnvironmentName)" } else { "$($e.Name)" }
        [pscustomobject]@{
            EnvironmentName = $envName
            DisplayName     = "$($e.DisplayName)"
            EnvironmentType = "$($e.EnvironmentType)"
            Location        = "$($e.Location)"
            IsDefault       = [bool](Get-ObjProp $eProps 'isDefault')
            HasDataverse    = [bool](Get-ObjProp $dvMeta 'instanceUrl')
            CreatedTime     = "$($e.CreatedTime)"
        }
    }
    Export-CsvSafe -Data $envRows -Name 'PowerPlatformEnvironments.csv'

    $appRows       = [System.Collections.Generic.List[object]]::new()
    $flowRows      = [System.Collections.Generic.List[object]]::new()
    $connectorRows = [System.Collections.Generic.List[object]]::new()
    foreach ($e in $envs) {
        $envName = if ($e.EnvironmentName) { "$($e.EnvironmentName)" } else { "$($e.Name)" }
        $envDisp = if ($e.DisplayName) { "$($e.DisplayName)" } else { $envName }

        try {
            foreach ($a in @(Get-AdminPowerApp -EnvironmentName $envName -ErrorAction Stop)) {
                $aProps = Get-ObjProp $a.Internal 'properties'
                $owner  = Get-ObjProp $a 'Owner'
                $ownerId = if (Get-ObjProp $owner 'userPrincipalName') { Get-ObjProp $owner 'userPrincipalName' }
                           elseif (Get-ObjProp $owner 'email')          { Get-ObjProp $owner 'email' }
                           else                                        { Get-ObjProp $owner 'displayName' }
                $conns = @((Get-ObjProp $aProps 'connectionReferences') |
                    ForEach-Object { $_.PSObject.Properties.Name } | Sort-Object -Unique)
                $shared = Get-ObjProp $aProps 'sharedUsers'
                $appRows.Add([pscustomobject]@{
                    EnvironmentName   = $envDisp
                    EnvironmentId     = $envName
                    AppName           = "$($a.AppName)"
                    DisplayName       = "$($a.DisplayName)"
                    AppType           = "$(Get-ObjProp $aProps 'appType')"
                    Owner             = "$ownerId"
                    CreatedTime       = "$($a.CreatedTime)"
                    LastModifiedTime  = "$($a.LastModifiedTime)"
                    SharedWithCount   = if ($shared) { @($shared).Count } else { '' }
                    ConnectorsUsed    = ($conns -join '; ')
                })
            }
        } catch {
            Write-Log "Get-AdminPowerApp failed for environment $envDisp : $($_.Exception.Message)" -Level WARN
        }

        try {
            foreach ($f in @(Get-AdminFlow -EnvironmentName $envName -ErrorAction Stop)) {
                $fProps  = Get-ObjProp $f.Internal 'properties'
                $defSum  = Get-ObjProp $fProps 'definitionSummary'
                $trig    = @(Get-ObjProp $defSum 'triggers' | Select-Object -First 1)
                $trigger = if ($trig.Count -gt 0) { "$(Get-ObjProp $trig[0] 'type')" } else { '' }
                $fConns  = @((Get-ObjProp $fProps 'connectionReferences') |
                    ForEach-Object { $_.PSObject.Properties.Name } | Sort-Object -Unique)
                $creator = Get-ObjProp $f 'CreatedBy'
                $creatorId = if (Get-ObjProp $creator 'userPrincipalName') { Get-ObjProp $creator 'userPrincipalName' }
                             elseif (Get-ObjProp $creator 'email')           { Get-ObjProp $creator 'email' }
                             else                                           { Get-ObjProp $creator 'displayName' }
                $flowRows.Add([pscustomobject]@{
                    EnvironmentName  = $envDisp
                    EnvironmentId    = $envName
                    FlowName         = "$($f.FlowName)"
                    DisplayName      = "$($f.DisplayName)"
                    State            = "$(Get-ObjProp $fProps 'state')"
                    Owner            = "$creatorId"
                    TriggerType      = $trigger
                    ConnectorsUsed   = ($fConns -join '; ')
                    CreatedTime      = "$($f.CreatedTime)"
                    LastModifiedTime = "$($f.LastModifiedTime)"
                })
            }
        } catch {
            Write-Log "Get-AdminFlow failed for environment $envDisp : $($_.Exception.Message)" -Level WARN
        }

        try {
            foreach ($c in @(Get-AdminPowerAppConnector -EnvironmentName $envName -ErrorAction Stop)) {
                # Get-AdminPowerAppConnector returns the environment's custom connectors
                $cCreator = Get-ObjProp $c 'Creator'
                $ccId = if (Get-ObjProp $cCreator 'userPrincipalName') { Get-ObjProp $cCreator 'userPrincipalName' }
                        else { Get-ObjProp $cCreator 'displayName' }
                $connectorRows.Add([pscustomobject]@{
                    EnvironmentName = $envDisp
                    EnvironmentId   = $envName
                    ConnectorName   = "$($c.ConnectorName)"
                    DisplayName     = "$($c.DisplayName)"
                    ConnectorType   = 'Custom'
                    CreatedBy       = "$ccId"
                    CreatedTime     = "$($c.CreatedTime)"
                })
            }
        } catch {
            Write-Log "Get-AdminPowerAppConnector failed for environment $envDisp : $($_.Exception.Message)" -Level WARN
        }
    }
    if ($appRows.Count -gt 0)       { Export-CsvSafe -Data $appRows.ToArray()       -Name 'PowerApps.csv' }
    if ($flowRows.Count -gt 0)      { Export-CsvSafe -Data $flowRows.ToArray()      -Name 'PowerAutomateFlows.csv' }
    if ($connectorRows.Count -gt 0) { Export-CsvSafe -Data $connectorRows.ToArray() -Name 'PowerPlatformConnectors.csv' }

    # DLP policies (tenant-wide) - https://learn.microsoft.com/en-us/powershell/module/microsoft.powerapps.administration.powershell/get-dlppolicy
    try {
        $dlpRows = foreach ($d in @(Get-DlpPolicy -ErrorAction Stop)) {
            $groups = Get-ObjProp $d 'connectorGroups'
            $summary = @($groups | ForEach-Object { "$(Get-ObjProp $_ 'classification'):$((Get-ObjProp $_ 'connectors').Count)" }) -join '; '
            [pscustomobject]@{
                PolicyName        = "$($d.PolicyName)"
                DisplayName       = "$($d.DisplayName)"
                DefaultGroup      = "$(Get-ObjProp $d 'defaultConnectorsClassification')"
                EnvironmentCount  = @($d.environments).Count
                ConnectorGroups   = $summary
                CreatedTime       = "$($d.CreatedTime)"
            }
        }
        if ($dlpRows.Count -gt 0) { Export-CsvSafe -Data $dlpRows -Name 'PowerPlatformDlpPolicies.csv' }
        $script:Summary.metrics.powerPlatformDlpCount = $dlpRows.Count
    } catch {
        Write-Log "Get-DlpPolicy failed: $($_.Exception.Message)" -Level WARN
    }

    # Power BI workspaces (optional module - separate prompt-less sign-in via the same identity)
    # https://learn.microsoft.com/en-us/powershell/module/microsoftpowerbimgmt.workspaces/get-powerbiworkspace
    if (Get-Module -ListAvailable MicrosoftPowerBIMgmt) {
        Invoke-Collector -Name 'PowerBIWorkspaces' -ScriptBlock {
        try {
            Import-Module MicrosoftPowerBIMgmt -DisableNameChecking -ErrorAction Stop
            if ($script:AppOnly) {
                # https://learn.microsoft.com/en-us/powershell/module/microsoftpowerbimgmt.profile/connect-powerbiserviceaccount
                $null = Connect-PowerBIServiceAccount -ServicePrincipal -ApplicationId $ClientId -CertificateThumbprint $CertificateThumbprint -Tenant $script:TenantGuid -ErrorAction Stop
            } else {
                $null = Connect-PowerBIServiceAccount -Tenant $script:TenantGuid -ErrorAction Stop
            }
            $ws = @(Get-PowerBIWorkspace -Scope Organization -ErrorAction Stop)
            $wsRows = foreach ($w in $ws) {
                [pscustomobject]@{
                    Id    = "$($w.Id)"
                    Name  = "$($w.Name)"
                    Type  = "$($w.Type)"
                    State = "$($w.State)"
                }
            }
            if ($wsRows.Count -gt 0) { Export-CsvSafe -Data $wsRows -Name 'PowerBIWorkspaces.csv' }
            $script:Summary.metrics.powerBiWorkspaceCount = $wsRows.Count
        } catch {
            Write-Log "Power BI collection failed: $($_.Exception.Message)" -Level WARN
            $script:Summary.skippedSections['PowerBI'] = "Power BI workspaces not collected: $($_.Exception.Message)"
        }
        }
    } else {
        $script:Summary.skippedSections['PowerBI'] = 'Module MicrosoftPowerBIMgmt missing - install it to include Power BI workspaces'
    }

    $script:Summary.metrics.powerPlatformEnvironmentCount = $envRows.Count
    $script:Summary.metrics.powerAppCount                 = $appRows.Count
    $script:Summary.metrics.powerAutomateFlowCount        = $flowRows.Count
    $script:Summary.metrics.customConnectorCount          = $connectorRows.Count
}

function Invoke-TeamsConfig {
    # Teams org configuration via the MicrosoftTeams module (federation, guest
    # access, policy inventory). Runs whenever the Teams child runs - unlike
    # TeamsPhone this is NOT licence-gated.
    if (-not $script:TeamsConnected) {
        Write-Log "MicrosoftTeams connection not established - skipping TeamsConfig." -Level WARN
        $script:Summary.skippedSections['TeamsConfig'] = 'Connect-MicrosoftTeams failed or was skipped'
        return
    }
    Invoke-Collector -Name 'TeamsFederation' -ScriptBlock {
    if (-not (Get-Command Get-CsTenantFederationConfiguration -ErrorAction SilentlyContinue)) {
        $script:CollectorStatusOverride = 'NotSupported'
        $script:Summary.skippedSections['TeamsFederation'] = 'Get-CsTenantFederationConfiguration missing from this MicrosoftTeams version'
        return
    }
    try {
        $fed = Get-CsTenantFederationConfiguration -ErrorAction Stop
        $fedRows = @([pscustomobject]@{
            AllowFederatedUsers          = $fed.AllowFederatedUsers
            AllowPublicUsers             = $fed.AllowPublicUsers
            AllowedDomains               = (@($fed.AllowedDomains.AllowedDomain | ForEach-Object Domain) -join '; ')
            BlockedDomains               = (@($fed.BlockedDomains | ForEach-Object Domain) -join '; ')
            TreatDiscoveredPartnersAsUnverified = "$($fed.TreatDiscoveredPartnersAsUnverified)"
        })
        Export-CsvSafe -Data $fedRows -Name 'TeamsFederation.csv'
    } catch {
        $modHint = Get-ModuleLoadHint -Message "$($_.Exception.Message)"
        Write-Log "Get-CsTenantFederationConfiguration failed: $($_.Exception.Message)$(if ($modHint) { " $modHint" })" -Level WARN
        if ($modHint) { $script:CollectorStatusOverride = 'DiscoveryFailed'; $script:CollectorErrorOverride = $modHint }
    }
    }
    Invoke-Collector -Name 'TeamsGuestConfig' -ScriptBlock {
    $gcRows = [System.Collections.Generic.List[object]]::new()
    $gcMissing = 0
    if (-not (Get-Command Get-CsTeamsClientConfiguration -ErrorAction SilentlyContinue)) { $gcMissing++ } else {
    try {
        $cc = Get-CsTeamsClientConfiguration -ErrorAction Stop
        $gcRows.Add([pscustomobject]@{
            Policy             = 'TeamsClientConfiguration'
            AllowGuestUser                 = $cc.AllowGuestUser
            AllowScopedPeopleSearchandAccess = "$($cc.AllowScopedPeopleSearchandAccess)"
            AllowEmailIntoChannel          = $cc.AllowEmailIntoChannel
            AllowDropBox                   = $cc.AllowDropBox
            AllowGoogleDrive               = $cc.AllowGoogleDrive
            AllowBox                       = $cc.AllowBox
            AllowShareFile                 = $cc.AllowShareFile
            AllowEgnyte                    = $cc.AllowEgnyte
            AllowOrganizationTab           = "$($cc.AllowOrganizationTab)"
        })
    } catch {
        $modHint = Get-ModuleLoadHint -Message "$($_.Exception.Message)"
        Write-Log "Get-CsTeamsClientConfiguration failed: $($_.Exception.Message)$(if ($modHint) { " $modHint" })" -Level WARN
        if ($modHint) { $script:CollectorStatusOverride = 'DiscoveryFailed'; $script:CollectorErrorOverride = $modHint }
    }
    }
    if (-not (Get-Command Get-CsTeamsGuestMeetingConfiguration -ErrorAction SilentlyContinue)) { $gcMissing++ } else {
    try {
        $gm = Get-CsTeamsGuestMeetingConfiguration -ErrorAction Stop
        $gcRows.Add([pscustomobject]@{
            Policy             = 'TeamsGuestMeetingConfiguration'
            AllowGuestUser                 = ''
            AllowScopedPeopleSearchandAccess = ''
            AllowEmailIntoChannel          = ''
            AllowDropBox                   = ''
            AllowGoogleDrive               = ''
            AllowBox                       = ''
            AllowShareFile                 = ''
            AllowEgnyte                    = ''
            AllowOrganizationTab           = ''
            ScreenSharingMode              = "$($gm.ScreenSharingMode)"
            AllowMeetNow                   = "$($gm.AllowMeetNow)"
        })
    } catch {
        $modHint = Get-ModuleLoadHint -Message "$($_.Exception.Message)"
        Write-Log "Get-CsTeamsGuestMeetingConfiguration failed: $($_.Exception.Message)$(if ($modHint) { " $modHint" })" -Level WARN
        if ($modHint) { $script:CollectorStatusOverride = 'DiscoveryFailed'; $script:CollectorErrorOverride = $modHint }
    }
    }
    if (-not (Get-Command Get-CsTeamsGuestMessagingConfiguration -ErrorAction SilentlyContinue)) { $gcMissing++ } else {
    try {
        $gm2 = Get-CsTeamsGuestMessagingConfiguration -ErrorAction Stop
        $gcRows.Add([pscustomobject]@{
            Policy             = 'TeamsGuestMessagingConfiguration'
            AllowGuestUser                 = ''
            AllowScopedPeopleSearchandAccess = ''
            AllowEmailIntoChannel          = ''
            AllowDropBox                   = ''
            AllowGoogleDrive               = ''
            AllowBox                       = ''
            AllowShareFile                 = ''
            AllowEgnyte                    = ''
            AllowOrganizationTab           = ''
            ScreenSharingMode              = ''
            AllowMeetNow                   = ''
            AllowImmersiveReader           = "$($gm2.AllowImmersiveReader)"
            AllowMemes                     = "$($gm2.AllowMemes)"
            AllowStickers                  = "$($gm2.AllowStickers)"
            AllowGiphy                     = "$($gm2.AllowGiphy)"
        })
    } catch {
        $modHint = Get-ModuleLoadHint -Message "$($_.Exception.Message)"
        Write-Log "Get-CsTeamsGuestMessagingConfiguration failed: $($_.Exception.Message)$(if ($modHint) { " $modHint" })" -Level WARN
        if ($modHint) { $script:CollectorStatusOverride = 'DiscoveryFailed'; $script:CollectorErrorOverride = $modHint }
    }
    }
    if ($gcMissing -ge 3) {
        $script:CollectorStatusOverride = 'NotSupported'
        $script:Summary.skippedSections['TeamsGuestConfig'] = 'Guest configuration cmdlets missing from this MicrosoftTeams version'
    } elseif ($gcMissing -gt 0) {
        Write-Log "Teams guest config: $gcMissing cmdlet(s) missing from this MicrosoftTeams version." -Level WARN
    }
    if ($gcRows.Count -gt 0) { Export-CsvSafe -Data $gcRows.ToArray() -Name 'TeamsGuestConfig.csv' }
    }
    # Policy inventory (names only - per-policy user assignment counts need a
    # per-user Get-CsOnlineUser pass, which is too heavy for an inventory).
    Invoke-Collector -Name 'TeamsPolicies' -ScriptBlock {
    $polRows = [System.Collections.Generic.List[object]]::new()
    # https://learn.microsoft.com/en-us/powershell/module/teams/ - policy cmdlets.
    # Get-CsTeamsUpdatePolicy does not exist; the update policy cmdlet is
    # Get-CsTeamsUpdateManagementPolicy (see Learn). A cmdlet missing from the
    # session is recorded as NotSupported for that sub-item, not an error.
    $polDefs = @(
        @{ Type = 'MeetingPolicy';      Cmdlet = 'Get-CsTeamsMeetingPolicy' },
        @{ Type = 'MessagingPolicy';    Cmdlet = 'Get-CsTeamsMessagingPolicy' },
        @{ Type = 'AppSetupPolicy';     Cmdlet = 'Get-CsTeamsAppSetupPolicy' },
        @{ Type = 'AppPermissionPolicy';Cmdlet = 'Get-CsTeamsAppPermissionPolicy' },
        @{ Type = 'CallingPolicy';      Cmdlet = 'Get-CsTeamsCallingPolicy' },
        @{ Type = 'UpdatePolicy';       Cmdlet = 'Get-CsTeamsUpdateManagementPolicy' }
    )
    $missingCmdlets = [System.Collections.Generic.List[string]]::new()
    foreach ($p in $polDefs) {
        if (-not (Get-Command $p.Cmdlet -ErrorAction SilentlyContinue)) { $missingCmdlets.Add($p.Cmdlet); continue }
        try {
            foreach ($pol in @(& ([scriptblock]::Create("$($p.Cmdlet) -ErrorAction Stop")))) {
                $polRows.Add([pscustomobject]@{
                    PolicyType = $p.Type
                    PolicyName = "$($pol.Identity)"
                })
            }
        } catch {
            $modHint = Get-ModuleLoadHint -Message "$($_.Exception.Message)"
            Write-Log "$($p.Cmdlet) failed: $($_.Exception.Message)$(if ($modHint) { " $modHint" })" -Level WARN
            if ($modHint) { $script:CollectorErrorOverride = $modHint }
        }
    }
    if ($missingCmdlets.Count -ge $polDefs.Count) {
        $script:CollectorStatusOverride = 'NotSupported'
        $script:Summary.skippedSections['TeamsPolicies'] = "Teams policy cmdlets missing from this MicrosoftTeams version: $($missingCmdlets -join ', ')"
    } elseif ($missingCmdlets.Count -gt 0) {
        Write-Log "Teams policy cmdlets missing from this MicrosoftTeams version (skipped): $($missingCmdlets -join ', ')" -Level WARN
    }
    if ($polRows.Count -gt 0) { Export-CsvSafe -Data $polRows.ToArray() -Name 'TeamsPolicies.csv' }
    }
}

function Invoke-TeamsPhone {
    # Teams Phone / voice via the MicrosoftTeams module (runs in its own process)
    if (-not $script:TeamsConnected) {
        Write-Log "MicrosoftTeams connection not established - skipping the Teams Phone section." -Level WARN
        $script:Summary.metrics.teamsPhone = $null
        $script:Summary.skippedSections['TeamsPhone'] = 'Connect-MicrosoftTeams failed or was skipped'
        return
    }
    $phoneUsers = @(Get-CsOnlineUser -ErrorAction SilentlyContinue |
        Where-Object { $_.EnterpriseVoiceEnabled -or $_.LineUri -or $_.OnPremLineUri } |
        Select-Object UserPrincipalName, EnterpriseVoiceEnabled, LineUri, OnPremLineUri, FeatureTypes)
    if ($phoneUsers) { Export-CsvSafe -Data $phoneUsers -Name 'TeamsPhoneUsers.csv' }

    $numbers = @(Get-CsPhoneNumberAssignment -ErrorAction SilentlyContinue |
        Select-Object TelephoneNumber, NumberType, AssignedPstnTargetId, PstnAssignmentStatus, City, ActivationState)
    if ($numbers) { Export-CsvSafe -Data $numbers -Name 'TeamsPhoneNumbers.csv' }

    $gw = @(Get-CsOnlinePSTNGateway -ErrorAction SilentlyContinue | Select-Object Identity, Fqdn, Enabled, SipSignalingPort)
    if ($gw) { Export-CsvSafe -Data $gw -Name 'TeamsPhoneGateways.csv' }

    $vr = @(Get-CsOnlineVoiceRoute -ErrorAction SilentlyContinue | Select-Object Identity, OnlinePstnGatewayList, OnlinePstnUsages, Priority)
    if ($vr) { Export-CsvSafe -Data $vr -Name 'TeamsPhoneVoiceRoutes.csv' }

    $aa = @(Get-CsAutoAttendant -ErrorAction SilentlyContinue | Select-Object Name, Identity, ApplicationInstances, LanguageId, TimeZoneId)
    if ($aa) { Export-CsvSafe -Data $aa -Name 'TeamsAutoAttendants.csv' }

    $cq = @(Get-CsCallQueue -ErrorAction SilentlyContinue | Select-Object Name, Identity, Agents, RoutingMethod)
    if ($cq) { Export-CsvSafe -Data $cq -Name 'TeamsCallQueues.csv' }

    $mp = @(Get-CsTeamsMeetingPolicy -ErrorAction SilentlyContinue | Select-Object Identity)
    if ($mp) { Export-CsvSafe -Data @($mp | ForEach-Object { [pscustomobject]@{ PolicyName = "$($_.Identity)" } }) -Name 'TeamsMeetingPolicies.csv' }

    $script:Summary.metrics.teamsPhoneUserCount   = $phoneUsers.Count
    $script:Summary.metrics.teamsPhoneNumberCount = $numbers.Count
    $script:Summary.metrics.teamsPhone = ($phoneUsers.Count -gt 0 -or $numbers.Count -gt 0)
}

function Invoke-Devices {
    $intuneLicensed = Test-LicenseGate -Capability 'intune' -Section 'Intune' -What 'Intune device management'
    $md = @()
    $mdRows = @()
    if ($intuneLicensed) {
    $md = Get-GraphAll -Uri 'https://graph.microsoft.com/beta/deviceManagement/managedDevices?$select=id,deviceName,operatingSystem,osVersion,managedDeviceOwnerType,enrolledDateTime,lastSyncDateTime,complianceState,userPrincipalName,model,manufacturer,azureADDeviceId,joinType&$top=999'
    $mdRows = foreach ($d in $md) {
        [pscustomobject]@{
            Id                    = $d.id
            DeviceName            = $d.deviceName
            OperatingSystem       = $d.operatingSystem
            OsVersion             = $d.osVersion
            OwnerType             = $d.managedDeviceOwnerType
            JoinType              = $d.joinType
            EnrolledDateTime      = $d.enrolledDateTime
            LastSyncDateTime      = $d.lastSyncDateTime
            ComplianceState       = $d.complianceState
            UserPrincipalName     = $d.userPrincipalName
            Model                 = $d.model
            Manufacturer          = $d.manufacturer
            AzureADDeviceId       = $d.azureADDeviceId
        }
    }
    Export-CsvSafe -Data $mdRows -Name 'IntuneDevices.csv'
    }

    $devices = Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/devices?$select=id,displayName,trustType,operatingSystem,operatingSystemVersion,approximateLastSignInDateTime,isManaged,isCompliant,accountEnabled&$top=999'
    $devRows = foreach ($d in $devices) {
        $join = switch ($d.trustType) { 'AzureAd' { 'Entra joined' } 'ServerAd' { 'Hybrid Entra joined' } 'Workplace' { 'Entra registered' } default { "$($d.trustType)" } }
        [pscustomobject]@{
            Id                            = $d.id
            DisplayName                   = $d.displayName
            JoinType                      = $join
            TrustType                     = $d.trustType
            OperatingSystem               = $d.operatingSystem
            OperatingSystemVersion        = $d.operatingSystemVersion
            ApproximateLastSignInDateTime = $d.approximateLastSignInDateTime
            IsManaged                     = $d.isManaged
            IsCompliant                   = $d.isCompliant
            AccountEnabled                = $d.accountEnabled
        }
    }
    Export-CsvSafe -Data $devRows -Name 'EntraDevices.csv'

    if ($intuneLicensed) {
    Invoke-Collector -Name 'AutopilotDevices' -ScriptBlock {
    try {
        $ap = Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/deviceManagement/windowsAutopilotDeviceIdentities?$select=id,serialNumber,productKey,groupTag,displayName,manufacturer,model,enrollmentState&$top=999'
        $apRows = @($ap | ForEach-Object {
            [pscustomobject]@{
                Id              = $_.id
                SerialNumber    = $_.serialNumber
                GroupTag        = $_.groupTag
                Manufacturer    = $_.manufacturer
                Model           = $_.model
                EnrollmentState = $_.enrollmentState
            }
        })
        if ($apRows) { Export-CsvSafe -Data $apRows -Name 'AutopilotDevices.csv' }
        $script:Summary.metrics.autopilotDeviceCount = $apRows.Count
    } catch {
        # autopilotDeviceCount stays unset on failure - 'Unknown', never a false 0
        $apStatus = $null
        if ($_.Exception.Response) { $apStatus = [int]$_.Exception.Response.StatusCode }
        if ($apStatus -eq 500) {
            Write-Log "Microsoft Graph returned 500 for windowsAutopilotDeviceIdentities on every retry - verify in Intune admin center" -Level WARN
        } else {
            Write-Log "Autopilot devices could not be fetched: $($_.Exception.Message)" -Level WARN
        }
        $script:CollectorStatusOverride = 'DiscoveryFailed'
        $script:CollectorErrorOverride  = "$($_.Exception.Message)"
    }
    }

    $policyRows = [System.Collections.Generic.List[object]]::new()
    $policyEndpoints = @(
        @{ Name = 'deviceCompliancePolicies';    Uri = 'https://graph.microsoft.com/v1.0/deviceManagement/deviceCompliancePolicies?$select=id,displayName,lastModifiedDateTime'; Type = 'Compliance' },
        @{ Name = 'deviceConfigurations';        Uri = 'https://graph.microsoft.com/v1.0/deviceManagement/deviceConfigurations?$select=id,displayName,lastModifiedDateTime';   Type = 'Configuration' },
        @{ Name = 'configurationPolicies';       Uri = 'https://graph.microsoft.com/beta/deviceManagement/configurationPolicies?$select=id,name,lastModifiedDateTime';         Type = 'SettingsCatalog' },
        @{ Name = 'mobileApps';                  Uri = 'https://graph.microsoft.com/v1.0/deviceAppManagement/mobileApps?$select=id,displayName,lastModifiedDateTime';          Type = 'App' },
        @{ Name = 'managedAppPolicies';          Uri = 'https://graph.microsoft.com/v1.0/deviceAppManagement/managedAppPolicies?$select=id,displayName,lastModifiedDateTime';  Type = 'AppProtection' }
    )
    foreach ($pe in $policyEndpoints) {
        try {
            foreach ($p in (Get-GraphAll -Uri $pe.Uri)) {
                $policyRows.Add([pscustomobject]@{
                    PolicyType    = $pe.Type
                    Name          = if ($p.displayName) { $p.displayName } else { $p.name }
                    Id            = $p.id
                    LastModified  = $p.lastModifiedDateTime
                })
            }
        } catch {
            Write-Log "Intune policy $($pe.Name) failed: $($_.Exception.Message)" -Level WARN
        }
    }
    if ($policyRows.Count -gt 0) { Export-CsvSafe -Data $policyRows.ToArray() -Name 'IntunePolicies.csv' }
    } else {
        $script:Summary.skippedSections['AutopilotDevices'] = "Not collected: no license for Intune device management in the tenant"
        $script:Summary.skippedSections['IntunePolicies']  = "Not collected: no license for Intune device management in the tenant"
        $script:Summary.metrics.intuneDeviceCount = 0
        $script:Summary.metrics.autopilotDeviceCount = 0
        $script:Summary.metrics.intunePoliciesByType = @{}
    }

    $script:Summary.metrics.intuneDeviceCount = if ($mdRows) { $mdRows.Count } else { 0 }
    $byOs = @{}; foreach ($g in ($mdRows | Group-Object OperatingSystem)) { $byOs[$g.Name] = $g.Count }
    $script:Summary.metrics.intuneDevicesByOS = $byOs
    $byJoin = @{}; foreach ($g in ($devRows | Group-Object JoinType)) { $byJoin[$g.Name] = $g.Count }
    $script:Summary.metrics.entraDevicesByJoinType = $byJoin
    $script:Summary.metrics.entraDeviceCount = $devRows.Count
    $polByType = @{}; foreach ($g in ($policyRows | Group-Object PolicyType)) { $polByType[$g.Name] = $g.Count }
    $script:Summary.metrics.intunePoliciesByType = $polByType
}

function Invoke-Usage {
    $reports = @(
        @{ Endpoint = 'getEmailActivityUserDetail';       Csv = 'UsageEmailActivity.csv' },
        @{ Endpoint = 'getTeamsUserActivityUserDetail';   Csv = 'UsageTeamsActivity.csv' },
        @{ Endpoint = 'getMailboxUsageDetail';            Csv = 'UsageMailboxUsage.csv' },
        @{ Endpoint = 'getOffice365ActiveUserDetail';     Csv = 'UsageActiveUsers.csv' }
    )
    foreach ($r in $reports) {
        try { $null = Get-GraphReport -Endpoint $r.Endpoint -CsvName $r.Csv }
        catch { Write-Log "Report $($r.Endpoint) failed: $($_.Exception.Message)" -Level WARN }
    }
    # OneDrive usage report - collected here in the Graph child (the OneDrive section
    # runs in the SharePoint child and cannot call Graph). Skipped when the OneDrive
    # Graph fallback already wrote it (same process can only know via the file).
    $odUsagePath = Join-Path $attachDir 'OneDriveUsage.csv'
    if (-not (Test-Path $odUsagePath)) {
        try {
            $usage = Get-GraphReport -Endpoint 'getOneDriveUsageAccountDetail' -CsvName 'OneDriveUsage.csv'
            if ($usage -and -not (Test-Path $odUsagePath)) {
                $script:Summary.metrics.oneDriveFileCount = ($usage | Measure-Object 'File Count' -Sum).Sum
            }
        } catch {
            Write-Log "OneDrive usage report failed: $($_.Exception.Message)" -Level WARN
        }
    }

    # Additional D30 reports (all support period=D30; activations has no period)
    Invoke-Collector -Name 'UsageM365Apps' -ScriptBlock {
    try { $null = Get-GraphReport -Endpoint 'getM365AppUserDetail' -CsvName 'UsageM365Apps.csv' }
    catch { Write-Log "getM365AppUserDetail failed: $($_.Exception.Message)" -Level WARN }
    }
    Invoke-Collector -Name 'UsageOfficeActivations' -ScriptBlock {
    try {
        # getOffice365ActivationsUserDetail takes no period parameter
        $null = Get-GraphReport -Endpoint 'getOffice365ActivationsUserDetail' -Period '' -CsvName 'UsageOfficeActivations.csv'
    } catch { Write-Log "getOffice365ActivationsUserDetail failed: $($_.Exception.Message)" -Level WARN }
    }
    Invoke-Collector -Name 'UsageGroupsActivity' -ScriptBlock {
    try { $null = Get-GraphReport -Endpoint 'getOffice365GroupsActivityDetail' -CsvName 'UsageGroupsActivity.csv' }
    catch { Write-Log "getOffice365GroupsActivityDetail failed: $($_.Exception.Message)" -Level WARN }
    }
    Invoke-Collector -Name 'UsageYammer' -ScriptBlock {
    try { $null = Get-GraphReport -Endpoint 'getYammerActivityUserDetail' -CsvName 'UsageYammer.csv' }
    catch { Write-Log "getYammerActivityUserDetail failed: $($_.Exception.Message)" -Level WARN }
    }
    Invoke-Collector -Name 'UsageTeamsDevices' -ScriptBlock {
    try { $null = Get-GraphReport -Endpoint 'getTeamsDeviceUsageUserDetail' -CsvName 'UsageTeamsDevices.csv' }
    catch { Write-Log "getTeamsDeviceUsageUserDetail failed: $($_.Exception.Message)" -Level WARN }
    }

    # Copilot usage - the report moved to the /copilot path segment and is
    # available on v1.0 (the old /reports/ beta path returns 400). Periods are
    # D7/D28/D90/D180/ALL - D30 is not valid. Reports.Read.All + a reports role;
    # data only covers users with a Microsoft 365 Copilot license.
    # https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/reports/copilotreportroot-getmicrosoft365copilotusageuserdetail
    Invoke-Collector -Name 'UsageCopilot' -ScriptBlock {
    try {
        $tmp = Join-Path $env:TEMP ("copilot_{0}.csv" -f [guid]::NewGuid().ToString('N'))
        try {
            Invoke-MgGraphRequest -Method GET -Uri "https://graph.microsoft.com/v1.0/copilot/reports/getMicrosoft365CopilotUsageUserDetail(period='D28')" -OutputFilePath $tmp -ErrorAction Stop
            if ((Test-Path $tmp) -and (Get-Item $tmp).Length -gt 0) {
                $crows = Import-Csv $tmp
                if ($crows) { Export-CsvSafe -Data $crows -Name 'UsageCopilot.csv' }
                $script:Summary.metrics.copilotUsageUserCount = @($crows).Count
            }
        } finally { Remove-Item $tmp -Force -ErrorAction SilentlyContinue }
    } catch {
        $cStatus = $null
        if ($_.Exception.Response) { $cStatus = [int]$_.Exception.Response.StatusCode }
        if ($cStatus -eq 403) {
            # Reports.Read.All consent or a supported reports role missing.
            $script:CollectorStatusOverride = 'NotSupported'
            $script:Summary.skippedSections['UsageCopilot'] = "Copilot usage report denied (403): $($_.Exception.Message)"
            Write-Log "Copilot usage report denied (403) - Reports.Read.All / reports admin role missing?" -Level WARN
        } else {
            # 400 (or other errors): the report is unavailable for the tenant -
            # only users with a Microsoft 365 Copilot license appear in it.
            $script:CollectorStatusOverride = 'NotLicensed'
            $script:Summary.skippedSections['UsageCopilot'] = "Copilot usage report not collected: $($_.Exception.Message) - the report requires Microsoft 365 Copilot licenses (no license or no Copilot usage in the tenant)"
            Write-Log "Copilot usage report failed ($($_.Exception.Message)) - likely no Copilot licenses in the tenant." -Level WARN
        }
    }
    }

    # Longer windows - the same reports at D90 / D180 (Advanced)
    Invoke-Collector -Name 'UsageD90' -ScriptBlock {
    foreach ($r in @(
        @{ Endpoint = 'getEmailActivityUserDetail';     Csv = 'UsageEmailActivityD90.csv' },
        @{ Endpoint = 'getTeamsUserActivityUserDetail'; Csv = 'UsageTeamsActivityD90.csv' },
        @{ Endpoint = 'getOffice365ActiveUserDetail';   Csv = 'UsageActiveUsersD90.csv' },
        @{ Endpoint = 'getOffice365GroupsActivityDetail'; Csv = 'UsageGroupsActivityD90.csv' }
    )) {
        try { $null = Get-GraphReport -Endpoint $r.Endpoint -Period 'D90' -CsvName $r.Csv }
        catch { Write-Log "Report $($r.Endpoint) D90 failed: $($_.Exception.Message)" -Level WARN }
    }
    }
    Invoke-Collector -Name 'UsageD180' -ScriptBlock {
    foreach ($r in @(
        @{ Endpoint = 'getEmailActivityUserDetail';     Csv = 'UsageEmailActivityD180.csv' },
        @{ Endpoint = 'getTeamsUserActivityUserDetail'; Csv = 'UsageTeamsActivityD180.csv' },
        @{ Endpoint = 'getOffice365ActiveUserDetail';   Csv = 'UsageActiveUsersD180.csv' },
        @{ Endpoint = 'getOffice365GroupsActivityDetail'; Csv = 'UsageGroupsActivityD180.csv' }
    )) {
        try { $null = Get-GraphReport -Endpoint $r.Endpoint -Period 'D180' -CsvName $r.Csv }
        catch { Write-Log "Report $($r.Endpoint) D180 failed: $($_.Exception.Message)" -Level WARN }
    }
    }
    $script:Summary.metrics.concealedReports = $script:ConcealedReports
}

function Resolve-DnsField {
    param([string]$Name, [string]$Type)
    try {
        $r = Resolve-DnsName -Name $Name -Type $Type -ErrorAction Stop -DnsOnly
        $txt = @($r | Where-Object { $_.Type -eq 'TXT' } | ForEach-Object { ($_.Strings -join '') })
        if ($Type -eq 'TXT' -and $txt) { return ($txt -join ' | ') }
        $vals = @($r | Where-Object { $_.Type -eq $Type } | ForEach-Object {
            switch ($Type) {
                'MX'     { "$($_.Preference) $($_.NameExchange)" }
                'CNAME'  { $_.NameHost }
                'A'      { $_.IPAddress }
                default  { "$_" }
            }
        })
        return ($vals -join '; ')
    } catch { return '' }
}

function Invoke-Dns {
    $domains = @()
    if ($script:Summary.metrics.PSObject.Properties['domains']) {
        $domains = @($script:Summary.metrics.domains | Where-Object { $_ -notmatch '\.onmicrosoft\.com$' })
    }
    if ($domains.Count -eq 0 -and (Test-Path (Join-Path $attachDir 'Domains.csv'))) {
        $domains = @((Import-Csv (Join-Path $attachDir 'Domains.csv') | Where-Object { $_.IsVerified -eq 'True' -and $_.Id -notmatch '\.onmicrosoft\.com$' }).Id)
    }
    if ($domains.Count -eq 0) {
        Write-Log "DNS: no verified domains found (requires Domains.csv from the Tenant section)." -Level WARN
        $script:Summary.skippedSections['Dns'] = 'No domain list available - run the Tenant section first'
        return
    }
    $rows = foreach ($d in $domains) {
        $txt = Resolve-DnsField -Name $d -Type 'TXT'
        $spf = if ($txt -match 'v=spf1') { ($txt -split '\|' | Where-Object { $_ -match 'v=spf1' }) -join ' | ' } else { '' }
        $msVerify = ($txt -match 'MS=ms\d+')
        [pscustomobject]@{
            Domain              = $d
            MX                  = Resolve-DnsField -Name $d -Type 'MX'
            SPF                 = $spf
            HasSPF              = [bool]$spf
            MSVerification      = $msVerify
            DMARC               = Resolve-DnsField -Name "_dmarc.$d" -Type 'TXT'
            Autodiscover        = Resolve-DnsField -Name "autodiscover.$d" -Type 'CNAME'
            DkimSelector1       = Resolve-DnsField -Name "selector1._domainkey.$d" -Type 'CNAME'
            DkimSelector2       = Resolve-DnsField -Name "selector2._domainkey.$d" -Type 'CNAME'
            EnterpriseRegistration = Resolve-DnsField -Name "enterpriseregistration.$d" -Type 'CNAME'
            EnterpriseEnrollment   = Resolve-DnsField -Name "enterpriseenrollment.$d" -Type 'CNAME'
            MtaSts                 = Resolve-DnsField -Name "_mta-sts.$d" -Type 'TXT'
            SmtpTls                = Resolve-DnsField -Name "_smtp._tls.$d" -Type 'TXT'
        }
    }
    Export-CsvSafe -Data $rows -Name 'Dns.csv'
    $script:Summary.metrics.dnsCheckedDomains = $rows.Count
    $script:Summary.metrics.domainsMissingSpf   = @($rows | Where-Object { -not $_.HasSPF } | ForEach-Object Domain)
    $script:Summary.metrics.domainsMissingDmarc = @($rows | Where-Object { -not $_.DMARC } | ForEach-Object Domain)

    # Third-party mail/security gateway evidence (concrete records only -
    # Mimecast/Proofpoint/Hornetsecurity/Barracuda/CodeTwo/Exclaimer + external MX)
    Invoke-Collector -Name 'ThirdPartyEvidence' -ScriptBlock {
    $connDir = $attachDir
    $inConn  = @(); $outConn = @(); $trules = @()
    foreach ($f in @('InboundConnectors.csv','OutboundConnectors.csv','TransportRules.csv')) {
        $p = Join-Path $connDir $f
        if (Test-Path $p) {
            $imp = @(Import-Csv $p)
            if ($f -eq 'InboundConnectors.csv')  { $inConn  = $imp }
            if ($f -eq 'OutboundConnectors.csv') { $outConn = $imp }
            if ($f -eq 'TransportRules.csv')     { $trules  = $imp }
        }
    }
    $evRows = @(ConvertTo-ThirdPartyEvidence -DnsRows $rows -OutboundConnectors $outConn -InboundConnectors $inConn -TransportRules $trules)
    if ($evRows.Count -gt 0) { Export-CsvSafe -Data $evRows -Name 'ThirdPartyEvidence.csv' }
    $script:Summary.metrics.thirdPartyEvidenceCount = $evRows.Count
    }
}

function Invoke-TargetExchange {
    # Exchange parts of CrossTenant - run in the Exchange child process (requires an EXO connection)
    if (-not $script:ExoConnected) {
        $script:Summary.skippedSections['TargetExchange'] = 'Requires an active Exchange Online connection'
        Write-Log "TargetExchange: EXO not connected - skipping." -Level WARN
        return
    }
    try {
        $orgRel = @(Get-OrganizationRelationship -ErrorAction Stop | Select-Object Name, DomainNames, FreeBusyAccessEnabled, MailboxMoveEnabled, Enabled)
        if ($orgRel) { Export-CsvSafe -Data $orgRel -Name 'OrganizationRelationships.csv' }
        $script:Summary.metrics.orgRelationshipCount = $orgRel.Count
    } catch {
        Write-Log "Get-OrganizationRelationship failed: $($_.Exception.Message)" -Level WARN
        $script:Summary.failedSections['TargetExchange.Get-OrganizationRelationship'] = $_.Exception.Message
    }
    try {
        $migEp = @(Get-MigrationEndpoint -ErrorAction Stop | Select-Object Identity, EndpointType, RemoteServer)
        if ($migEp) { Export-CsvSafe -Data $migEp -Name 'MigrationEndpoints.csv' }
        $script:Summary.metrics.migrationEndpointCount = $migEp.Count
    } catch {
        Write-Log "Get-MigrationEndpoint failed: $($_.Exception.Message)" -Level WARN
        $script:Summary.failedSections['TargetExchange.Get-MigrationEndpoint'] = $_.Exception.Message
    }
    try {
        $ad = @(Get-AcceptedDomain -ErrorAction Stop | Select-Object DomainName, DomainType)
        if ($ad) { Export-CsvSafe -Data $ad -Name 'AcceptedDomains.csv' }
    } catch {
        Write-Log "Get-AcceptedDomain failed: $($_.Exception.Message)" -Level WARN
        $script:Summary.failedSections['TargetExchange.Get-AcceptedDomain'] = $_.Exception.Message
    }
    try {
        $mu = @(Get-MailUser -ResultSize Unlimited -ErrorAction Stop)
        $script:Summary.metrics.mailUserCount = $mu.Count
        if ($mu) { Export-CsvSafe -Data @($mu | Select-Object DisplayName, UserPrincipalName, PrimarySmtpAddress, ExternalEmailAddress) -Name 'MailUsers.csv' }
    } catch {
        Write-Log "Get-MailUser failed: $($_.Exception.Message)" -Level WARN
        $script:Summary.failedSections['TargetExchange.Get-MailUser'] = $_.Exception.Message
    }
}

function Invoke-CrossTenant {
    try {
        $cta = Invoke-MgGraphRequest -OutputType PSObject -Method GET -Uri 'https://graph.microsoft.com/v1.0/policies/crossTenantAccessPolicy/default'
        $script:Summary.metrics.crossTenantDefaultB2bDirectConnect = ($cta.b2bDirectConnectInbound | ConvertTo-Json -Compress -Depth 5)
    } catch {
        Write-Log "crossTenantAccessPolicy/default failed: $($_.Exception.Message)" -Level WARN
    }
    try {
        $partners = Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/policies/crossTenantAccessPolicy/partners'
        $pRows = @($partners | ForEach-Object {
            [pscustomobject]@{
                TenantId      = $_.tenantId
                B2bDirectConnectInbound = ($_.b2bDirectConnectInbound | ConvertTo-Json -Compress -Depth 5)
                B2bCollaborationInbound = ($_.b2bCollaborationInbound | ConvertTo-Json -Compress -Depth 5)
                InboundTrust  = ($_.inboundTrust | ConvertTo-Json -Compress -Depth 5)
            }
        })
        if ($pRows) { Export-CsvSafe -Data $pRows -Name 'CrossTenantPartners.csv' }
        $script:Summary.metrics.crossTenantPartnerCount = $pRows.Count
    } catch {
        Write-Log "crossTenantAccessPolicy/partners failed: $($_.Exception.Message)" -Level WARN
    }
    try {
        $mto = Invoke-MgGraphRequest -OutputType PSObject -Method GET -Uri 'https://graph.microsoft.com/beta/tenantRelationships/multiTenantOrganization'
        $script:Summary.metrics.multiTenantOrganization = $mto.displayName
    } catch {
        $script:Summary.metrics.multiTenantOrganization = $null
    }

    # Comparison with the source inventory
    if ($SourceInventoryPath -and (Test-Path (Join-Path $SourceInventoryPath 'attachments'))) {
        $srcAtt = Join-Path $SourceInventoryPath 'attachments'
        $srcDomainsCsv = Join-Path $srcAtt 'Domains.csv'
        $srcUsersCsv   = Join-Path $srcAtt 'Users.csv'
        if (Test-Path $srcDomainsCsv) {
            $srcDomains = Import-Csv $srcDomainsCsv | Where-Object { $_.IsVerified -eq 'True' -and $_.Id -notmatch '\.onmicrosoft\.com$' }
            $conflicts = foreach ($sd in $srcDomains) {
                $exists = $false
                try {
                    $null = Invoke-MgGraphRequest -OutputType PSObject -Method GET -Uri "https://graph.microsoft.com/v1.0/domains/$($sd.Id)"
                    $exists = $true
                } catch {
                    # Only 404 means "does not exist in target"; other errors (e.g. 403) give unknown status
                    $st = $null; if ($_.Exception.Response) { $st = [int]$_.Exception.Response.StatusCode }
                    if ($st -ne 404 -and $_.Exception.Message -notmatch 'NotFound|404|does not exist') {
                        $exists = 'Unknown'
                        $script:Summary.failedSections["DomainConflict.$($sd.Id)"] = "Domain lookup failed: $($_.Exception.Message)"
                    }
                }
                [pscustomobject]@{
                    SourceDomain   = $sd.Id
                    VerifiedInTarget = $exists
                    Conflict       = $exists
                }
            }
            Export-CsvSafe -Data $conflicts -Name 'DomainConflicts.csv'
            $script:Summary.metrics.domainConflicts        = @($conflicts | Where-Object { $_.Conflict -eq $true }).Count
            $script:Summary.metrics.domainConflictsUnknown = @($conflicts | Where-Object { $_.Conflict -eq 'Unknown' }).Count
        }
        if (Test-Path $srcUsersCsv) {
            $srcUsers = Import-Csv $srcUsersCsv
            $tgtUsers = @()
            $tgtCsv = Join-Path $attachDir 'Users.csv'
            if (Test-Path $tgtCsv) { $tgtUsers = Import-Csv $tgtCsv }
            if (-not $tgtUsers) {
                $tgtUsers = @(Get-GraphAll -Uri 'https://graph.microsoft.com/v1.0/users?$select=id,userPrincipalName,mail,proxyAddresses,displayName&$top=999' | ForEach-Object {
                    [pscustomobject]@{ UserPrincipalName = $_.userPrincipalName; Mail = $_.mail; ProxyAddresses = ($_.proxyAddresses -join '; '); DisplayName = $_.displayName }
                })
            }
            $matchRows = [System.Collections.Generic.List[object]]::new()
            foreach ($su in $srcUsers) {
                $srcSmtps = @($su.ProxyAddresses -split ';' | Where-Object { $_ -match '^smtp:' } | ForEach-Object { $_ -replace '^smtp:','' })
                if ($su.Mail) { $srcSmtps += $su.Mail }
                $srcPrefix = ($su.UserPrincipalName -split '@')[0]
                foreach ($tu in $tgtUsers) {
                    $tgtSmtps = @("$($tu.ProxyAddresses)" -split ';' | Where-Object { $_ -match '^smtp:' } | ForEach-Object { $_ -replace '^smtp:','' })
                    if ($tu.Mail) { $tgtSmtps += $tu.Mail }
                    $matchType = $null
                    if (($srcSmtps | Where-Object { $tgtSmtps -contains $_ })) { $matchType = 'SMTP-adresse' }
                    elseif (($tu.UserPrincipalName -split '@')[0] -eq $srcPrefix -and $srcPrefix) { $matchType = 'UPN prefix' }
                    elseif ($tu.DisplayName -and $su.DisplayName -and $tu.DisplayName -eq $su.DisplayName) { $matchType = 'DisplayName' }
                    if ($matchType) {
                        $matchRows.Add([pscustomobject]@{
                            SourceUPN     = $su.UserPrincipalName
                            SourceMail    = $su.Mail
                            TargetUPN     = $tu.UserPrincipalName
                            TargetMail    = $tu.Mail
                            MatchType     = $matchType
                        })
                        break
                    }
                }
            }
            if ($matchRows.Count -gt 0) { Export-CsvSafe -Data $matchRows.ToArray() -Name 'UserMatches.csv' }
            $script:Summary.metrics.userMatches = $matchRows.Count
        }
    }
}

# ---------- Dispatcher ----------

$sectionFunctions = @{
    Tenant      = { Invoke-Collector -Name 'Tenant'      -ScriptBlock { Invoke-Tenant } }
    Licenses    = { Invoke-Collector -Name 'Licenses'    -ScriptBlock { Invoke-Licenses } }
    Users       = { Invoke-Collector -Name 'Users'       -ScriptBlock { if ($Role -eq 'Target') { Invoke-TargetUsers } else { Invoke-Users } } }
    Groups      = { Invoke-Collector -Name 'Groups'      -ScriptBlock { Invoke-Groups } }
    Roles       = { Invoke-Collector -Name 'Roles'       -ScriptBlock { Invoke-Roles } }
    Security    = { Invoke-Collector -Name 'Security'    -ScriptBlock { Invoke-Security } }
    Apps        = { Invoke-Collector -Name 'Apps'        -ScriptBlock { Invoke-Apps } }
    AppSignIns  = { Invoke-Collector -Name 'AppSignIns'  -ScriptBlock { Invoke-AppSignIns } }
    Exchange    = { Invoke-Collector -Name 'Exchange'    -ScriptBlock { Invoke-Exchange } }
    Purview     = { Invoke-Collector -Name 'Purview'     -ScriptBlock { Invoke-Purview } }
    OneDrive    = { Invoke-Collector -Name 'OneDrive'    -ScriptBlock { Invoke-OneDrive } }
    SharePoint  = { Invoke-Collector -Name 'SharePoint'  -ScriptBlock { Invoke-SharePoint } }
    Teams       = { Invoke-Collector -Name 'Teams'       -ScriptBlock { Invoke-Teams } }
    TeamsConfig = { Invoke-Collector -Name 'TeamsConfig' -ScriptBlock { Invoke-TeamsConfig } }
    TeamsPhone  = { Invoke-Collector -Name 'TeamsPhone'  -ScriptBlock { Invoke-TeamsPhone } }
    PowerPlatform = { Invoke-Collector -Name 'PowerPlatform' -ScriptBlock { Invoke-PowerPlatform } }
    Devices     = { Invoke-Collector -Name 'Devices'     -ScriptBlock { Invoke-Devices } }
    Usage       = { Invoke-Collector -Name 'Usage'       -ScriptBlock { Invoke-Usage } }
    Dns         = { Invoke-Collector -Name 'Dns'         -ScriptBlock { Invoke-Dns } }
    CrossTenant = { Invoke-Collector -Name 'CrossTenant' -ScriptBlock { Invoke-CrossTenant } }
    TargetExchange = { Invoke-Collector -Name 'TargetExchange' -ScriptBlock { Invoke-TargetExchange } }
}

# Sections distributed across service groups (process isolation due to MSAL conflicts)
$groupSections = @{
    Graph      = @('Tenant','Licenses','Users','Groups','Roles','Security','Apps','AppSignIns','Teams','Devices','Usage','CrossTenant')
    Exchange   = @('Exchange','Purview','TargetExchange')
    SharePoint = @('OneDrive','SharePoint')
    Teams      = @('TeamsConfig','TeamsPhone')
    PowerPlatform = @('PowerPlatform')
}

$allSections = if ($Role -eq 'Source') { $SourceSections } else { $TargetSections }
if ($ServiceGroup) {
    # Child process: -Sections is already filtered by the orchestrator (may contain
    # internal names like TeamsPhone or explicit fallback sections)
    $requested = if ($Sections) { @($Sections) } else { @($groupSections[$ServiceGroup] | Where-Object { $allSections -contains $_ }) }
} else {
    $requested = $allSections
    if ($Sections)     { $requested = @($requested | Where-Object { $Sections -contains $_ }) }
}
if ($SkipSections) { $requested = @($requested | Where-Object { $SkipSections -notcontains $_ }) }

function Get-PartialSummary {
    param([string]$Group)
    $p = Join-Path $outDir "summary.$Group.json"
    if (Test-Path $p) { return ((Get-Content $p -Raw) -replace '(?m)^(\s*)"":', '$1"(unknown)":' | ConvertFrom-Json) }
    return $null
}

function Save-Summary {
    param([string]$FileName)
    $path = Join-Path $outDir $FileName
    # Partial files are merged with existing content so re-runs (fallback/resume) do not delete earlier data
    if ($FileName -ne 'summary.json' -and (Test-Path $path)) {
        $old = (Get-Content $path -Raw) -replace '(?m)^(\s*)"":', '$1"(unknown)":' | ConvertFrom-Json
        foreach ($bucket in 'metrics','failedSections','skippedSections') {
            if ($old.$bucket) {
                foreach ($prop in $old.$bucket.PSObject.Properties) {
                    # Old errors for sections that just ran again must not reappear
                    if ($bucket -ne 'metrics' -and $requested -contains $prop.Name) { continue }
                    if (-not $script:Summary[$bucket].Contains($prop.Name)) { $script:Summary[$bucket][$prop.Name] = $prop.Value }
                }
            }
        }
        if ($old.collectedBy -and -not $script:Summary.collectedBy) { $script:Summary.collectedBy = $old.collectedBy }
    }
    # Empty keys (e.g. devices without a join type) cannot be read by ConvertFrom-Json
    ($script:Summary | ConvertTo-Json -Depth 8) -replace '(?m)^(\s*)"":', '$1"(unknown)":' | Out-File -FilePath $path -Encoding utf8BOM
    Write-Log "Summary written to $FileName"
}

# =====================================================================
# CHILD-PROCESS MODE (-ServiceGroup set internally)
# =====================================================================
if ($ServiceGroup) {
    Write-Log "=== Child process '$ServiceGroup' started: $TenantName ($Role), tenant $TenantId ==="

    # Resolve -TenantId (idempotent for a GUID)
    try {
        $script:TenantGuid = Resolve-TenantId -TenantIdOrDomain $TenantId
    } catch {
        Write-Log "Could not resolve -TenantId '$TenantId': $($_.Exception.Message)" -Level ERROR
        $script:Summary.failedSections['All'] = "TenantId could not be resolved: $($_.Exception.Message)"
        Save-Summary -FileName "summary.$ServiceGroup.json"
        exit 1
    }

    $script:ExoConnected   = $false
    $script:IppsConnected  = $false
    $script:TeamsConnected = $false
    $script:SpoAvailable   = $false
    $script:PowerPlatformConnected = $false
    $script:InitialDomain  = $null
    $script:OrgDisplayName = $null
    $script:GuestMode      = $false

    # Read the Graph partial for guestMode/initialDomain/collectedBy (produced by the Graph child process)
    $graphPartial = Get-PartialSummary -Group 'Graph'
    if ($graphPartial -and $graphPartial.metrics) {
        $gm = $graphPartial.metrics
        if ($gm.PSObject.Properties['guestMode'])      { $script:GuestMode     = [bool]$gm.guestMode }
        if ($gm.PSObject.Properties['initialDomain'])  { $script:InitialDomain = $gm.initialDomain }
        if ($gm.PSObject.Properties['signedInAccount']){ $script:Summary.collectedBy = $gm.signedInAccount }
        if ($gm.PSObject.Properties['tenantDisplayName']) { $script:OrgDisplayName = $gm.tenantDisplayName }
        if ($gm.PSObject.Properties['licenseCapabilities']) { $script:LicenseCaps = $gm.licenseCapabilities }
    }

    # Determine the sections for this group
    $toRun = @($requested | Where-Object { $groupSections[$ServiceGroup] -contains $_ })

    $exitCode = 0
    try {
        switch ($ServiceGroup) {
            'Graph' {
                if (-not (Get-Module -ListAvailable Microsoft.Graph.Authentication)) {
                    $script:Summary.failedSections['Graph'] = 'Module Microsoft.Graph.Authentication missing'
                    throw 'Module Microsoft.Graph.Authentication missing'
                }
                $scopes = if ($Role -eq 'Source') {
                    @('User.Read.All','Group.Read.All','Directory.Read.All','Organization.Read.All','AuditLog.Read.All',
                      'Reports.Read.All','Policy.Read.All','Application.Read.All','RoleManagement.Read.Directory',
                      'UserAuthenticationMethod.Read.All','DeviceManagementManagedDevices.Read.All',
                      'DeviceManagementConfiguration.Read.All','DeviceManagementServiceConfig.Read.All',
                      'DeviceManagementApps.Read.All','TeamSettings.Read.All','Channel.ReadBasic.All','TeamMember.Read.All',
                      'Domain.Read.All','Sites.Read.All','eDiscovery.Read.All',
                      'AppCatalog.Read.All','TeamsAppInstallation.ReadForTeam','Tasks.Read',
                      'Synchronization.Read.All','DelegatedAdminRelationship.Read.All','AdministrativeUnit.Read.All',
                      'RoleAssignmentSchedule.Read.Directory','RoleEligibilitySchedule.Read.Directory')
                } else {
                    @('User.Read.All','Directory.Read.All','Organization.Read.All','Domain.Read.All','Policy.Read.All','AuditLog.Read.All',
                      'RoleManagement.Read.Directory','RoleEligibilitySchedule.Read.Directory','RoleAssignmentSchedule.Read.Directory')
                }
                try {
                    Disconnect-MgGraph -ErrorAction SilentlyContinue | Out-Null
                    if ($DisableWAM -and (Get-Command Set-MgGraphOption -ErrorAction SilentlyContinue)) {
                        # Local client setting (not a tenant change): use browser sign-in instead of WAM
                        Set-MgGraphOption -DisableLoginByWAM $true
                    }
                    $mgParams = @{ TenantId = $script:TenantGuid; ContextScope = 'Process'; NoWelcome = $true; ErrorAction = 'Stop' }
                    if ($script:AppOnly) {
                        # https://learn.microsoft.com/en-us/powershell/microsoftgraph/app-only
                        $mgParams['ClientId'] = $ClientId
                        $mgParams['CertificateThumbprint'] = $CertificateThumbprint
                    } else {
                        $mgParams['Scopes'] = $scopes
                        if ($UseDeviceCode) { $mgParams['UseDeviceCode'] = $true }
                    }
                    try {
                        Connect-MgGraph @mgParams
                    } catch {
                        $chain = @(); $ex = $_.Exception
                        while ($ex) { $chain += "[$($ex.GetType().Name)] $($ex.Message)"; $ex = $ex.InnerException }
                        Write-Log ("Connect-MgGraph exception chain: " + ($chain -join ' --> ')) -Level ERROR
                        throw ($chain -join ' --> ')
                    }
                    $ctx = Get-MgContext

                    # --- Tenant guard: reject data from the wrong tenant ---
                    $org = (Invoke-MgGraphRequest -OutputType PSObject -Method GET -Uri 'https://graph.microsoft.com/v1.0/organization?$select=id,displayName,verifiedDomains').value | Select-Object -First 1
                    if ($ctx.TenantId -ne $script:TenantGuid -or $org.id -ne $script:TenantGuid) {
                        Write-Log "Connected to the wrong tenant: $($org.displayName) ($($org.id)) - expected $($script:TenantGuid)" -Level ERROR
                        $script:Summary.failedSections['TenantGuard'] = "Connected to the wrong tenant: $($org.displayName) ($($org.id))"
                        Save-Summary -FileName "summary.$ServiceGroup.json"
                        exit 1
                    }
                    $script:TenantGuid     = $org.id
                    $script:OrgDisplayName = $org.displayName
                    $script:InitialDomain  = ($org.verifiedDomains | Where-Object isInitial | Select-Object -First 1).name
                    Write-Host "`n=== Connected to tenant: $($org.displayName) ($($org.id)) ===" -ForegroundColor Cyan
                    Write-Log "Tenant-guard OK: $($org.displayName) ($($org.id))"
                    $script:Summary.metrics.tenantId          = $org.id
                    $script:Summary.metrics.tenantDisplayName = $org.displayName
                    $script:Summary.metrics.initialDomain     = $script:InitialDomain
                    $script:Summary.metrics.tenantIdVerified  = $true

                    # --- /me: guest or member? (not available in app-only mode) ---
                    $me = $null
                    if (-not $script:AppOnly) {
                        try { $me = Invoke-MgGraphRequest -OutputType PSObject -Method GET -Uri 'https://graph.microsoft.com/v1.0/me?$select=userPrincipalName,userType,mail' } catch { $me = $null }
                    }
                    $account = if ($script:AppOnly) { "app:$ClientId" } elseif ($me -and $me.userPrincipalName) { $me.userPrincipalName } else { $ctx.Account }
                    $script:Summary.collectedBy = $account
                    if ($script:AppOnly) {
                        $script:GuestMode = $false
                    } elseif ($me -and $me.userType -eq 'Guest') {
                        $script:GuestMode = $true
                    } elseif (-not $me) {
                        $accDomain = ("$account" -split '@')[-1]
                        $script:GuestMode = -not (@($org.verifiedDomains | ForEach-Object name) -icontains $accDomain)
                    }
                    $script:Summary.metrics.signedInAccount     = $account
                    $script:Summary.metrics.collectedByUserType = if ($script:AppOnly) { 'Application' } elseif ($script:GuestMode) { 'Guest' } else { 'Member' }
                    $script:Summary.metrics.guestMode           = $script:GuestMode
                    if ($script:GuestMode) {
                        Write-Log "Signed in as GUEST ($account) - SharePoint admin and Exchange PowerShell limited; Graph fallbacks are used." -Level WARN
                        Write-Host "Signed in as guest ($account) - limited data for Exchange and SharePoint (Graph fallback is used)." -ForegroundColor Yellow
                    } elseif ($script:AppOnly) {
                        Write-Log "Graph connected as app $ClientId to tenant $($ctx.TenantId)"
                    } else {
                        Write-Log "Graph connected as $account (member) to tenant $($ctx.TenantId)"
                    }

                    # Fallback states in this process (no EXO/IPPS/SPO connected here)
                    $script:ExoConnected = $false
                    $script:IppsConnected = $false

                    # Explicit fallback sections (e.g. -Sections Exchange,Purview in a re-run after an EXO failure)
                    $explicitFallback = @($requested | Where-Object { $_ -in 'Exchange','Purview','OneDrive','SharePoint' })
                    foreach ($s in $explicitFallback) {
                        if ($toRun -notcontains $s) { $toRun += $s }
                    }
                    # In guest mode the Graph process also covers OneDrive/SharePoint (SPO not possible for guests)
                    if ($script:GuestMode -and -not $explicitFallback) {
                        foreach ($s in 'OneDrive','SharePoint') {
                            if (($requested -contains $s) -and ($toRun -notcontains $s)) { $toRun += $s }
                        }
                    }
                } catch {
                    $modHint = Get-ModuleLoadHint -Message "$($_.Exception.Message)"
                    Write-Log "Connect-MgGraph failed: $($_.Exception.Message)$(if ($modHint) { " $modHint" })" -Level ERROR
                    $script:Summary.failedSections['GraphLogin'] = "Connect-MgGraph failed: $($_.Exception.Message)"
                    foreach ($s in $toRun) { $script:Summary.failedSections[$s] = "Connect-MgGraph failed: $($_.Exception.Message)" }
                    $toRun = @()
                }
            }
            'Exchange' {
                if (-not (Get-Module -ListAvailable ExchangeOnlineManagement)) {
                    $script:Summary.skippedSections['Exchange'] = 'Module ExchangeOnlineManagement missing'
                    foreach ($s in $toRun) { $script:Summary.skippedSections[$s] = 'Module ExchangeOnlineManagement missing' }
                    $toRun = @()
                    break
                }
                try {
                    $exoParams = @{ ShowBanner = $false; ErrorAction = 'Stop' }
                    if ($script:AppOnly) {
                        # https://learn.microsoft.com/en-us/powershell/exchange/app-only-auth-powershell-v2
                        $exoParams['AppId'] = $ClientId
                        $exoParams['CertificateThumbprint'] = $CertificateThumbprint
                        $exoParams['Organization'] = $script:InitialDomain
                    }
                    if ($DisableWAM) { $exoParams['DisableWAM'] = $true }
                    if ($script:GuestMode -and $script:InitialDomain) {
                        $exoParams['DelegatedOrganization'] = $script:InitialDomain
                        Write-Log "Exchange: connecting as guest via -DelegatedOrganization $($script:InitialDomain) ..."
                    } elseif (-not $script:GuestMode -and $script:Summary.collectedBy) {
                        $exoParams['UserPrincipalName'] = $script:Summary.collectedBy
                    }
                    if ($UseDeviceCode) { $exoParams['Device'] = $true; $exoParams.Remove('UserPrincipalName') }
                    Connect-ExchangeOnline @exoParams

                    # --- EXO tenant-guard ---
                    $exoTenant = $null
                    try { $exoTenant = (Get-ConnectionInformation | Select-Object -First 1).TenantID } catch {}
                    if (-not $exoTenant) {
                        try { $exoTenant = (Get-OrganizationConfig -ErrorAction Stop).Identity } catch {}
                    }
                    if (-not $exoTenant) {
                        Write-Log "Exchange tenant could not be verified - rejecting the connection." -Level ERROR
                        try { Disconnect-ExchangeOnline -Confirm:$false -ErrorAction SilentlyContinue | Out-Null } catch {}
                        $script:Summary.failedSections['Exchange'] = 'Exchange tenant could not be verified'
                        $toRun = @($toRun | Where-Object { $_ -ne 'Exchange' })
                    } elseif ($exoTenant -ne $script:TenantGuid -and $exoTenant -ne $script:InitialDomain) {
                        Write-Log "Exchange connected to the wrong tenant ($exoTenant, expected $($script:TenantGuid))." -Level ERROR
                        try { Disconnect-ExchangeOnline -Confirm:$false -ErrorAction SilentlyContinue | Out-Null } catch {}
                        $script:Summary.failedSections['Exchange'] = "Exchange connected to the wrong tenant ($exoTenant)"
                        $toRun = @($toRun | Where-Object { $_ -ne 'Exchange' })
                    } else {
                        $script:ExoConnected = $true
                        Write-Log "Exchange Online connected (tenant: $exoTenant)."
                    }
                } catch {
                    $wamHint = if ($_.Exception.Message -match 'WAM|broker|InteractiveBrowser') { ' Possible WAM/broker error - try -DisableWAM.' } else { '' }
                    $modHint = Get-ModuleLoadHint -Message "$($_.Exception.Message)"
                    if ($modHint) { $wamHint = "$wamHint $modHint" }
                    if ($script:GuestMode) {
                        Write-Log "Connect-ExchangeOnline failed as guest: $($_.Exception.Message).$wamHint" -Level WARN
                        Write-Log "Exchange Online PowerShell does not necessarily support B2B guest administrators (DelegatedOrganization is documented for CSP/GDAP). Use a member account in Contoso for full Exchange data. Graph fallback is used." -Level WARN
                    } else {
                        Write-Log "Connect-ExchangeOnline failed: $($_.Exception.Message).$wamHint" -Level ERROR
                    }
                    foreach ($s in 'Exchange' | Where-Object { $toRun -contains $_ }) {
                        $script:Summary.failedSections[$s] = "Connect-ExchangeOnline failed: $($_.Exception.Message) - deferred to Graph fallback"
                    }
                    # This process has no Graph session - the section fallback cannot run here
                    $toRun = @($toRun | Where-Object { $_ -ne 'Exchange' })
                }

                if ($toRun -contains 'Purview' -and $script:ExoConnected) {
                    try {
                        $ippsParams = @{ ShowBanner = $false; ErrorAction = 'Stop' }
                        if ($script:AppOnly) {
                            $ippsParams['AppId'] = $ClientId
                            $ippsParams['CertificateThumbprint'] = $CertificateThumbprint
                            $ippsParams['Organization'] = $script:InitialDomain
                        }
                        if ($DisableWAM) { $ippsParams['DisableWAM'] = $true }
                        if ($script:GuestMode -and $script:InitialDomain) {
                            $ippsParams['DelegatedOrganization'] = $script:InitialDomain
                        } elseif (-not $script:GuestMode -and $script:Summary.collectedBy) {
                            $ippsParams['UserPrincipalName'] = $script:Summary.collectedBy
                        }
                        Connect-IPPSSession @ippsParams
                        $ippsTenant = $null
                        try { $ippsTenant = (Get-ConnectionInformation | Select-Object -First 1).TenantID } catch {}
                        if (-not $ippsTenant) {
                            Write-Log "IPPS tenant could not be verified - rejecting the connection." -Level ERROR
                            $script:Summary.failedSections['Purview'] = 'Purview tenant could not be verified'
                            $toRun = @($toRun | Where-Object { $_ -ne 'Purview' })
                        } elseif ($ippsTenant -ne $script:TenantGuid -and $ippsTenant -ne $script:InitialDomain) {
                            Write-Log "IPPS connected to the wrong tenant ($ippsTenant)." -Level ERROR
                            $script:Summary.failedSections['Purview'] = "Purview connected to the wrong tenant ($ippsTenant)"
                            $toRun = @($toRun | Where-Object { $_ -ne 'Purview' })
                        } else {
                            $script:IppsConnected = $true
                            Write-Log "Purview (IPPS) connected."
                        }
                    } catch {
                        $wamHint = if ($_.Exception.Message -match 'WAM|broker|InteractiveBrowser') { ' Possible WAM/broker error - try -DisableWAM.' } else { '' }
                        $modHint = Get-ModuleLoadHint -Message "$($_.Exception.Message)"
                        if ($modHint) { $wamHint = "$wamHint $modHint" }
                        if ($script:GuestMode) {
                            Write-Log "Connect-IPPSSession failed as guest: $($_.Exception.Message).$wamHint Exchange Online PowerShell does not necessarily support B2B guest administrators - Graph fallback (eDiscovery) is used." -Level WARN
                        } else {
                            Write-Log "Connect-IPPSSession failed: $($_.Exception.Message).$wamHint" -Level ERROR
                        }
                        $script:Summary.failedSections['Purview'] = "Connect-IPPSSession failed: $($_.Exception.Message) - deferred to Graph fallback"
                        $toRun = @($toRun | Where-Object { $_ -ne 'Purview' })
                    }
                } elseif ($toRun -contains 'Purview') {
                    $script:Summary.skippedSections['Purview'] = 'Requires an active Exchange Online connection - Graph fallback (eDiscovery) is used'
                    $toRun = @($toRun | Where-Object { $_ -ne 'Purview' })
                }
            }
            'SharePoint' {
                if ($script:AppOnly) {
                    # Connect-SPOService has no certificate app-only support
                    # https://learn.microsoft.com/en-us/powershell/sharepoint/sharepoint-online/connect-sharepoint-online
                    $script:Summary.skippedSections['SharePointAdmin'] = 'SPO admin PowerShell does not support certificate app-only - Graph fallback used'
                    foreach ($s in $toRun) { $script:Summary.failedSections[$s] = 'SPO admin PowerShell does not support certificate app-only - deferred to Graph fallback' }
                    $toRun = @()
                    break
                }
                if ($script:GuestMode) {
                    # Guests do not have access to the SharePoint admin center
                    $script:Summary.skippedSections['SharePointAdmin'] = 'Guest accounts do not have access to SharePoint admin - Graph fallback is used'
                    Write-Log "Guest mode: Connect-SPOService is skipped." -Level WARN
                    foreach ($s in $toRun) { $script:Summary.failedSections[$s] = 'SharePoint admin not available as guest - deferred to Graph fallback' }
                    $toRun = @()   # no Graph session in this process - the Graph fallback pass runs them
                    break
                }
                if (-not (Get-Module -ListAvailable Microsoft.Online.SharePoint.PowerShell)) {
                    foreach ($s in $toRun) { $script:Summary.skippedSections[$s] = 'Module Microsoft.Online.SharePoint.PowerShell missing - Graph fallback used' }
                    $toRun = @()
                    break
                }
                $spoUrl = $SpoAdminUrl
                if (-not $spoUrl -and $script:InitialDomain -and $script:InitialDomain -match '^([^.]+)\.onmicrosoft\.com$') {
                    $spoUrl = "https://$($Matches[1])-admin.sharepoint.com"
                }
                if ($spoUrl) {
                    $spoErr = $null
                    for ($attempt = 1; $attempt -le 2 -and -not $script:SpoAvailable; $attempt++) {
                        try {
                            if (-not (Get-Command Connect-SPOService -ErrorAction SilentlyContinue)) {
                                # The module is not marked Core-compatible; Microsoft recommends -UseWindowsPowerShell in PowerShell 7
                                Import-Module Microsoft.Online.SharePoint.PowerShell -UseWindowsPowerShell -DisableNameChecking -WarningAction SilentlyContinue -ErrorAction Stop
                            }
                            if ($attempt -eq 1) { Write-Log "Connecting to SharePoint Online ($spoUrl) - if no sign-in window appears, check the taskbar." }
                            else { Write-Log "Retrying Connect-SPOService (attempt 2)..." }
                            Connect-SPOService -Url $spoUrl -ErrorAction Stop
                            $script:SpoAvailable = $true
                        } catch {
                            $spoErr = $_.Exception.Message
                            try { Disconnect-SPOService -ErrorAction SilentlyContinue | Out-Null } catch {}
                        }
                    }
                    if ($script:SpoAvailable) {
                        Write-Log "SharePoint Online connected ($spoUrl)."
                    } else {
                        Write-Log "Connect-SPOService failed: $spoErr - sections deferred to the Graph fallback." -Level WARN
                        $modHint = Get-ModuleLoadHint -Message $spoErr
                        if ($modHint) { Write-Log $modHint -Level WARN }
                        if ($spoErr -match 'OAuth|authentication session') {
                            Write-Log "Hint: 'No valid OAuth 2.0 authentication session exists' is a known SPO module sign-in issue - a rerun usually resolves it; the account also needs the SharePoint Administrator role." -Level WARN
                        }
                        $script:Summary.failedSections['SharePointAdmin'] = "Connect-SPOService failed: $spoErr"
                        # Keep the real reason per section and stop here - this process has no
                        # Graph session, so the Graph fallback inside the sections cannot run.
                        foreach ($s in $toRun) { $script:Summary.failedSections[$s] = "Connect-SPOService failed: $spoErr - deferred to Graph fallback" }
                        $toRun = @()
                    }
                } else {
                    Write-Log "SPO admin URL could not be derived - Graph fallback is used." -Level WARN
                    foreach ($s in $toRun) { $script:Summary.failedSections[$s] = 'SPO admin URL could not be derived - deferred to Graph fallback' }
                    $toRun = @()
                }
            }
            'Teams' {
                if (-not (Get-Module -ListAvailable MicrosoftTeams)) {
                    $script:Summary.skippedSections['TeamsPhone'] = 'Module MicrosoftTeams missing'
                    $toRun = @()
                    break
                }
                try {
                    $teamsParams = @{ TenantId = $script:TenantGuid; ErrorAction = 'Stop' }
                    if ($script:AppOnly) {
                        # https://learn.microsoft.com/en-us/microsoftteams/teams-powershell-application-authentication
                        $teamsParams['ApplicationId'] = $ClientId
                        $teamsParams['CertificateThumbprint'] = $CertificateThumbprint
                    } else {
                        if ($DisableWAM) { $teamsParams['DisableWAM'] = $true }
                        if ($UseDeviceCode) { $teamsParams['UseDeviceAuthentication'] = $true }
                    }
                    $connectResult = Connect-MicrosoftTeams @teamsParams
                    $csTenant = Resolve-TeamsTenantId -ConnectResult $connectResult -GetCsTenant { Get-CsTenant -ErrorAction Stop }
                    if (-not $csTenant) {
                        Write-Log "Teams tenant could not be verified - rejecting the connection." -Level ERROR
                        try { Disconnect-MicrosoftTeams -ErrorAction SilentlyContinue | Out-Null } catch {}
                        $script:Summary.failedSections['TeamsPhone'] = 'Teams tenant could not be verified'
                        $toRun = @()
                    } elseif ($csTenant -ne $script:TenantGuid) {
                        Write-Log "Microsoft Teams connected to the wrong tenant ($csTenant)." -Level ERROR
                        try { Disconnect-MicrosoftTeams -ErrorAction SilentlyContinue | Out-Null } catch {}
                        $script:Summary.failedSections['TeamsPhone'] = "Teams connected to the wrong tenant ($csTenant)"
                        $toRun = @()
                    } else {
                        $script:TeamsConnected = $true
                        Write-Log "Microsoft Teams connected (tenant: $csTenant)."
                    }
                } catch {
                    $wamHint = if ($_.Exception.Message -match 'WAM|broker|InteractiveBrowser') { ' Possible WAM/broker error - try -DisableWAM.' } else { '' }
                    $modHint = Get-ModuleLoadHint -Message "$($_.Exception.Message)"
                    if ($modHint) { $wamHint = "$wamHint $modHint" }
                    Write-Log "Connect-MicrosoftTeams failed: $($_.Exception.Message).$wamHint" -Level WARN
                    $script:Summary.failedSections['TeamsPhone'] = "Connect-MicrosoftTeams failed: $($_.Exception.Message)"
                    $toRun = @()
                }
            }
            'PowerPlatform' {
                # Microsoft.PowerApps.Administration.PowerShell is Windows
                # PowerShell-only; import via -UseWindowsPowerShell like the SPO
                # module. Sign-in: Power Platform admin / Global admin.
                # https://learn.microsoft.com/en-us/powershell/module/microsoft.powerapps.administration.powershell/
                if (-not (Get-Module -ListAvailable Microsoft.PowerApps.Administration.PowerShell)) {
                    $script:Summary.skippedSections['PowerPlatform'] = 'Module Microsoft.PowerApps.Administration.PowerShell missing - install it with Install-Module Microsoft.PowerApps.Administration.PowerShell to include Power Platform'
                    $toRun = @()
                    break
                }
                try {
                    if (-not (Get-Command Add-PowerAppsAccount -ErrorAction SilentlyContinue)) {
                        Import-Module Microsoft.PowerApps.Administration.PowerShell -UseWindowsPowerShell -DisableNameChecking -WarningAction SilentlyContinue -ErrorAction Stop
                    }
                    # -TenantID pins the sign-in to this tenant (the account may be a guest elsewhere)
                    if ($script:AppOnly) {
                        # https://learn.microsoft.com/en-us/power-platform/admin/powershell-create-service-principal
                        $null = Add-PowerAppsAccount -ApplicationId $ClientId -CertificateThumbprint $CertificateThumbprint -TenantID $script:TenantGuid -ErrorAction Stop
                    } else {
                        $null = Add-PowerAppsAccount -TenantID $script:TenantGuid -ErrorAction Stop
                    }
                    # Tenant guard: the environments returned must belong to this tenant
                    $ppTenantId = $null
                    try {
                        $env0 = @(Get-AdminPowerAppEnvironment -ErrorAction Stop | Select-Object -First 1)
                        if ($env0.Count -gt 0) {
                            $eProps = Get-ObjProp $env0[0].Internal 'properties'
                            $ppTenantId = "$(Get-ObjProp $eProps 'tenantId')"
                            if (-not $ppTenantId) { $ppTenantId = "$(Get-ObjProp (Get-ObjProp $eProps 'linkedEnvironmentMetadata') 'tenantId')" }
                        }
                    } catch {}
                    if (-not $ppTenantId) {
                        # Environment objects do not always expose a tenant ID; the sign-in
                        # itself was pinned with -TenantID, so continue and say so.
                        Write-Log "Power Platform tenant ID not exposed by the environment objects - relying on Add-PowerAppsAccount -TenantID $($script:TenantGuid)." -Level WARN
                        $script:PowerPlatformConnected = $true
                    } elseif ($ppTenantId -ne $script:TenantGuid) {
                        Write-Log "Power Platform connected to the wrong tenant ($ppTenantId)." -Level ERROR
                        $script:Summary.failedSections['PowerPlatform'] = "Power Platform connected to the wrong tenant ($ppTenantId)"
                        $toRun = @()
                    } else {
                        $script:PowerPlatformConnected = $true
                        Write-Log "Power Platform connected (tenant: $ppTenantId)."
                    }
                } catch {
                    $modHint = Get-ModuleLoadHint -Message "$($_.Exception.Message)"
                    Write-Log "Add-PowerAppsAccount failed: $($_.Exception.Message)$(if ($modHint) { " $modHint" })" -Level WARN
                    $script:Summary.failedSections['PowerPlatform'] = "Add-PowerAppsAccount failed: $($_.Exception.Message)"
                    $toRun = @()
                }
            }
        }

        # ---- Run the group's sections ----
        foreach ($section in $toRun) {
            Write-Log "--- Section: $section ---"
            try {
                & $sectionFunctions[$section]
                Write-Log "Section $section done."
            } catch {
                Write-Log "Section $section failed: $($_.Exception.Message)" -Level ERROR
                $script:Summary.failedSections[$section] = $_.Exception.Message
            }
        }
    }
    finally {
        try { Disconnect-MgGraph -ErrorAction SilentlyContinue | Out-Null } catch {}
        try { Disconnect-ExchangeOnline -Confirm:$false -ErrorAction SilentlyContinue | Out-Null } catch {}
        try { Disconnect-SPOService -ErrorAction SilentlyContinue | Out-Null } catch {}
        try { Disconnect-MicrosoftTeams -ErrorAction SilentlyContinue | Out-Null } catch {}
        Write-Log "Child process '$ServiceGroup': connections closed."
    }

    if (-not $script:Summary.metrics.Contains('concealedReports')) {
        $script:Summary.metrics.concealedReports = $script:ConcealedReports
    }
    if ($script:CollectorRecords.Count -gt 0) {
        Export-CsvSafe -Data @($script:CollectorRecords) -Name "Collectors.$ServiceGroup.csv"
        $script:Summary.collectors = @($script:CollectorRecords)
    }
    Save-Summary -FileName "summary.$ServiceGroup.json"
    Write-Log "=== Child process '$ServiceGroup' done ==="
    if ($ChildPauseOnError -and ($exitCode -ne 0 -or $script:Summary.failedSections.Count -gt 0)) {
        Write-Host "`nChild process '$ServiceGroup' had errors (see above / Collection.log)." -ForegroundColor Yellow
        $null = Read-Host 'Press Enter to close the window'
    }
    exit $exitCode
}

# =====================================================================
# ORCHESTRATOR MODE (normal run)
# =====================================================================
Write-Log "=== Tenant inventory started: $TenantName ($Role) ==="
Write-Log "Sections to run: $($requested -join ', ')"

# ---- Resolve -TenantId to the tenant GUID ----
try {
    $script:TenantGuid = Resolve-TenantId -TenantIdOrDomain $TenantId
    Write-Log "TenantId '$TenantId' resolved to tenant GUID: $($script:TenantGuid)"
} catch {
    Write-Log "Could not resolve -TenantId '$TenantId': $($_.Exception.Message)" -Level ERROR
    $script:Summary.failedSections['All'] = "TenantId could not be resolved: $($_.Exception.Message)"
    Save-Summary -FileName 'summary.json'
    throw
}

$needGraph  = @($requested | Where-Object { $groupSections.Graph -contains $_ }).Count -gt 0
$needEXO    = @($requested | Where-Object { $groupSections.Exchange -contains $_ }).Count -gt 0
$needSPO    = @($requested | Where-Object { $groupSections.SharePoint -contains $_ }).Count -gt 0
$needTeams  = @($requested | Where-Object { $_ -in @('Teams','TeamsConfig','TeamsPhone') }).Count -gt 0
$needPP     = $requested -contains 'PowerPlatform'
$needDns    = $requested -contains 'Dns'

$pwshExe = Join-Path $PSHOME 'pwsh.exe'

function Start-Child {
    param([string]$Group, [string[]]$ChildSections)
    $label = switch ($Group) {
        'Graph'      { 'Microsoft Graph (users, groups, security, apps, devices, reports)' }
        'Exchange'   { 'Exchange Online + Purview (mailboxes, holds, mail flow, compliance)' }
        'SharePoint' { 'SharePoint Online admin (sites, OneDrive, tenant settings)' }
        'Teams'      { 'Microsoft Teams (telephony)' }
        'PowerPlatform' { 'Power Platform (environments, apps, flows, connectors, Power BI)' }
    }
    Write-Host "`n>>> Sign in to $TenantName ($script:TenantGuid) for $Group - $label" -ForegroundColor Cyan
    Write-Log "Starting child process: $Group $(if ($ChildSections) { "[$($ChildSections -join ', ')]" })"
    $argList = @('-NoProfile','-File', $PSCommandPath,
        '-Role', $Role, '-TenantName', $TenantName, '-TenantId', $script:TenantGuid,
        '-OutputFolder', $outDir, '-ServiceGroup', $Group)
    if ($ChildSections)    { $argList += @('-Sections', ($ChildSections -join ',')) }
    elseif ($Sections)     { $argList += @('-Sections', ($Sections -join ',')) }
    if ($SkipSections)     { $argList += @('-SkipSections', ($SkipSections -join ',')) }
    if ($SpoAdminUrl)      { $argList += @('-SpoAdminUrl', $SpoAdminUrl) }
    if ($SourceInventoryPath) { $argList += @('-SourceInventoryPath', $SourceInventoryPath) }
    if ($DisableWAM)       { $argList += '-DisableWAM' }
    if ($UseDeviceCode)    { $argList += '-UseDeviceCode' }
    if ($IncludeMicrosoftAppsInSignInLogs) { $argList += '-IncludeMicrosoftAppsInSignInLogs' }
    if ($SignInQueryThrottle -ne 4) { $argList += @('-SignInQueryThrottle', $SignInQueryThrottle) }
    if ($SignInLookbackDays -ne 30) { $argList += @('-SignInLookbackDays', $SignInLookbackDays) }
    if ($Level -ne 'Advanced')  { $argList += @('-Level', $Level) }
    if ($script:AppOnly)        { $argList += @('-ClientId', $ClientId, '-CertificateThumbprint', $CertificateThumbprint) }
    $quoted = $argList | ForEach-Object { if ("$_" -match '[\s"]') { '"' + ("$_" -replace '"','\"') + '"' } else { "$_" } }
    # -NewWindow: run the child process in its own console window (if the WAM sign-in cannot show in the current terminal).
    if (-not $NewWindow) {
        $proc = Start-Process -FilePath $pwshExe -ArgumentList $quoted -NoNewWindow -Wait -PassThru
    } else {
        Write-Host "    A new PowerShell window opens for sign-in and collection - follow the sign-in dialog there." -ForegroundColor Yellow
        $proc = Start-Process -FilePath $pwshExe -ArgumentList ($quoted + '-ChildPauseOnError') -Wait -PassThru
    }
    $code = $proc.ExitCode
    Write-Log "Child process $Group done (exit $code)."
    return $code
}

$childGroupsRun = [System.Collections.Generic.List[string]]::new()
$recovered = @{}   # sections that failed in their own child but succeeded in the Graph fallback pass
$abort = $false
$abortReason = $null

# 1) Graph child process (tenant guard + guest detection + all Graph sections)
if ($needGraph -or $needSPO -or $needEXO -or $needTeams) {
    $graphSecs = @($requested | Where-Object { $groupSections.Graph -contains $_ })
    if ($graphSecs.Count -eq 0 -and (Test-Path (Join-Path $outDir 'summary.Graph.json'))) {
        Write-Log "Resuming: using existing Graph data in $outDir (tenant guard already passed)."
        $code = 0
    } else {
        if ($graphSecs.Count -eq 0) { $graphSecs = @('Tenant') }   # tenant guard + guest detection required
        $code = Start-Child -Group 'Graph' -ChildSections $graphSecs
        $childGroupsRun.Add('Graph')
    }
    $gp = Get-PartialSummary -Group 'Graph'
    if ($gp -and $gp.failedSections -and $gp.failedSections.PSObject.Properties['TenantGuard']) {
        $abortReason = "connected to the wrong tenant ($($gp.failedSections.TenantGuard))"
    } elseif ($gp -and $gp.failedSections -and $gp.failedSections.PSObject.Properties['GraphLogin']) {
        $abortReason = "Graph sign-in failed: $($gp.failedSections.GraphLogin). Try again, possibly with -DisableWAM (the sign-in window may be hidden behind other windows)."
    } elseif ($code -ne 0 -or -not $gp) {
        $abortReason = "The Graph child process stopped unexpectedly (exit $code) - see the error above in the console."
    }
    if ($abortReason) {
        Write-Log "Collection aborting: $abortReason" -Level ERROR
        $abort = $true
    }
    $script:GuestMode = $false
    if ($gp -and $gp.metrics -and $gp.metrics.PSObject.Properties['guestMode']) { $script:GuestMode = [bool]$gp.metrics.guestMode }
}

# 2) Exchange child process (EXO + IPPS)
if (-not $abort -and $needEXO) {
    $code = Start-Child -Group 'Exchange' -ChildSections @($requested | Where-Object { $groupSections.Exchange -contains $_ })
    $childGroupsRun.Add('Exchange')
    $ep = Get-PartialSummary -Group 'Exchange'
    $exFail = @('Exchange','Purview' | Where-Object {
        ($requested -contains $_) -and
        (($ep -and $ep.failedSections -and $ep.failedSections.PSObject.Properties[$_]) -or
         ($ep -and $ep.skippedSections -and $ep.skippedSections.PSObject.Properties[$_]) -or -not $ep)
    })
    # A Purview "skipped" due to a missing EXO connection must also fall back to Graph
    if ($exFail.Count -gt 0) {
        Write-Log "Exchange sections failed/skipped ($($exFail -join ', ')) - running Graph fallback." -Level WARN
        $code = Start-Child -Group 'Graph' -ChildSections $exFail
        $childGroupsRun.Add('Graph')
        $gpFb = Get-PartialSummary -Group 'Graph'
        foreach ($s in $exFail) {
            if ($gpFb -and -not ($gpFb.failedSections -and $gpFb.failedSections.PSObject.Properties[$s])) { $recovered[$s] = $true }
        }
    }
}

# 3) SharePoint child process (member mode only)
if (-not $abort -and $needSPO -and -not $script:GuestMode) {
    $code = Start-Child -Group 'SharePoint' -ChildSections @($requested | Where-Object { $groupSections.SharePoint -contains $_ })
    $childGroupsRun.Add('SharePoint')
    $sp = Get-PartialSummary -Group 'SharePoint'
    $spFail = @('OneDrive','SharePoint' | Where-Object {
        ($requested -contains $_) -and
        (($sp -and $sp.failedSections -and $sp.failedSections.PSObject.Properties[$_]) -or
         ($sp -and $sp.skippedSections -and $sp.skippedSections.PSObject.Properties[$_]) -or -not $sp)
    })
    if ($spFail.Count -gt 0) {
        Write-Log "SharePoint sections failed ($($spFail -join ', ')) - running Graph fallback." -Level WARN
        $code = Start-Child -Group 'Graph' -ChildSections $spFail
        $childGroupsRun.Add('Graph')
        $gpFb = Get-PartialSummary -Group 'Graph'
        foreach ($s in $spFail) {
            if ($gpFb -and -not ($gpFb.failedSections -and $gpFb.failedSections.PSObject.Properties[$s])) { $recovered[$s] = $true }
        }
    }
} elseif ($needSPO -and $script:GuestMode) {
    Write-Log "Guest mode: SharePoint child process skipped - the Graph process already handled OneDrive/SharePoint via fallback."
}

# 4) Teams child process (TeamsConfig always; TeamsPhone is licence-gated)
if (-not $abort -and $needTeams) {
    # License gate: no Teams Phone license => only the TeamsConfig part runs
    $gp = Get-PartialSummary -Group 'Graph'
    $phoneLicensed = $null
    if ($gp -and $gp.metrics -and $gp.metrics.PSObject.Properties['licenseCapabilities']) {
        $lc = $gp.metrics.licenseCapabilities
        if ($lc.PSObject.Properties['teamsPhone']) { $phoneLicensed = [bool]$lc.teamsPhone }
    }
    $teamsSecs = @('TeamsConfig')
    if ($phoneLicensed -eq $false) {
        Write-Log "TeamsPhone skipped: no Teams Phone/Calling Plan license in the tenant." -Level WARN
        $script:Summary.skippedSections['TeamsPhone'] = 'Not collected: no license for Teams Phone in the tenant (servicePlan MCOEV/MCOPSTN/MCOCAP not found among active licenses)'
        $script:Summary.metrics.teamsPhone         = $false
        $script:Summary.metrics.teamsPhoneLicensed = $false
    } else {
        $teamsSecs += 'TeamsPhone'
    }
    $code = Start-Child -Group 'Teams' -ChildSections $teamsSecs
    $childGroupsRun.Add('Teams')
}

# 5) Power Platform child process (source role only - extra admin sign-in)
if (-not $abort -and $needPP) {
    $code = Start-Child -Group 'PowerPlatform' -ChildSections @('PowerPlatform')
    $childGroupsRun.Add('PowerPlatform')
}

# 6) DNS in the parent process (no module needed)
if (-not $abort -and $needDns) {
    Write-Log "--- Section: Dns ---"
    try {
        Invoke-Dns
        Write-Log "Section Dns done."
    } catch {
        Write-Log "Section Dns failed: $($_.Exception.Message)" -Level ERROR
        $script:Summary.failedSections['Dns'] = $_.Exception.Message
    }
}

# ---- Merge summary.<Group>.json -> summary.json ----
$mergedMetrics = [ordered]@{}
# Graph (incl. fallbacks) is merged first so real Exchange/SharePoint/Teams data overwrites fallback values.
# The partial files are left in place so a later resume (-OutputFolder) can build on them.
$partialFiles = @(Get-ChildItem (Join-Path $outDir 'summary.*.json') -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'summary.json' } |
    Sort-Object @{ Expression = { if ($_.Name -eq 'summary.Graph.json') { 0 } else { 1 } } }, Name)
foreach ($p in $partialFiles) {
    $part = (Get-Content $p.FullName -Raw) -replace '(?m)^(\s*)"":', '$1"(unknown)":' | ConvertFrom-Json
    if ($part.metrics) {
        foreach ($prop in $part.metrics.PSObject.Properties) { $mergedMetrics[$prop.Name] = $prop.Value }
    }
    if ($part.failedSections) {
        foreach ($prop in $part.failedSections.PSObject.Properties) {
            if ($recovered[$prop.Name]) { continue }   # the Graph fallback pass collected this section
            $script:Summary.failedSections[$prop.Name] = $prop.Value
        }
    }
    if ($part.skippedSections) {
        foreach ($prop in $part.skippedSections.PSObject.Properties) {
            if ($recovered[$prop.Name]) { continue }
            $script:Summary.skippedSections[$prop.Name] = $prop.Value
        }
    }
    if ($part.collectedBy -and -not $script:Summary.collectedBy) { $script:Summary.collectedBy = $part.collectedBy }
}
# If Exchange PowerShell succeeded, the fallback limitations from Graph no longer apply
$exPart = $partialFiles | Where-Object Name -eq 'summary.Exchange.json'
if ($exPart -and $mergedMetrics.Contains('holdsUnknown') -and -not $mergedMetrics['holdsUnknown']) {
    foreach ($k in 'Exchange','MailboxHolds','MailboxPermissions','Mailflow') {
        $script:Summary.failedSections.Remove($k); $script:Summary.skippedSections.Remove($k)
    }
}
foreach ($k in $mergedMetrics.Keys) { $script:Summary.metrics[$k] = $mergedMetrics[$k] }
if (-not $script:Summary.metrics.Contains('concealedReports')) {
    $script:Summary.metrics.concealedReports = $script:ConcealedReports
}

# ---- Merge Collectors.<Group>.csv (+ this process's own records) -> Collectors.csv ----
# A resume re-run can produce several records per collector; keep the latest by CollectedAt.
$mergedCollectors = @(Merge-CollectorRecords -AttachDir $attachDir -LegacyDir $outDir -OwnRecords $script:CollectorRecords)
if ($mergedCollectors.Count -gt 0) {
    Export-CsvSafe -Data $mergedCollectors -Name 'Collectors.csv'
    $script:Summary.collectors = $mergedCollectors
}
Save-Summary -FileName 'summary.json'
if ($abort) {
    Write-Log "=== Aborted: $abortReason Output: $outDir ===" -Level ERROR
    throw "Collection aborted - $abortReason"
}
Write-Log "=== Done. Output: $outDir ==="
Write-Host "`nDone. Inventory written to: $outDir" -ForegroundColor Green
