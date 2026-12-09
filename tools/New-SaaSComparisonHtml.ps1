<#
.SYNOPSIS
    Generates _SaaS-Migration-Tools/comparison.html from the markdown files.

.DESCRIPTION
    Reads Capability-Matrix.md, Coverage-Ranking.md and Pricing.md, embeds the
    parsed data as a JSON blob plus inline JS/CSS, and writes a self-contained
    static HTML page (no external scripts or fonts). Output is deterministic:
    no timestamps, UTF-8 without BOM, LF line endings - so a regenerated file
    is byte-identical to the committed one (see .gitattributes rule).
    Regenerate after editing the _SaaS-Migration-Tools/*.md data files.

.PARAMETER SourceFolder
    Folder with the markdown data files. Default: ../_SaaS-Migration-Tools.

.PARAMETER OutputPath
    HTML file to write. Default: <SourceFolder>/comparison.html.

.PARAMETER TenantProfilePath
    Optional ToolMatch.profile.json (see 00-Assessment\New-ToolMatchReport.ps1).
    When set the page gains a customer-confidential "Tenant match" tab, so the
    output must live under customers\<name>\ (enforced via Assert-CustomerDataPath).
#>
[CmdletBinding()]
param(
    [string]$SourceFolder = (Join-Path $PSScriptRoot '..\_SaaS-Migration-Tools'),
    [string]$OutputPath,
    [string]$TenantProfilePath
)
if (-not $OutputPath) { $OutputPath = Join-Path $SourceFolder 'comparison.html' }

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------- constants

function Get-ComparisonConfig {
    # Vendor order, Table A/B split and row classification used by all parsers.
    $vendors = [ordered]@{
        'Native'      = 'Microsoft-Native.md'
        'ShareGate'   = 'ShareGate.md'
        'Quest ODM'   = 'Quest-On-Demand-Migration.md'
        'AvePoint Fly'= 'AvePoint-Fly.md'
        'BitTitan'    = 'BitTitan-MigrationWiz.md'
        'Cloudiway'   = 'Cloudiway.md'
        'CloudM'      = 'CloudM-Migrate.md'
        'Saketa'      = 'Saketa-Migrator.md'
        'Apps4.Pro'   = 'Apps4Pro-Migration-Manager.md'
    }
    return [ordered]@{
        Vendors      = $vendors
        VendorNames  = @($vendors.Keys)
        VendorsA     = @('Native','ShareGate','Quest ODM','AvePoint Fly','BitTitan')
        VendorsB     = @('Cloudiway','CloudM','Saketa','Apps4.Pro')
        InfoRows     = @('Licensing model','Deployment','Required permissions')
        WorkSections = @('Identity','Exchange','OneDrive','SharePoint','Teams','Other workloads')
        # Display grouping: 'Other workloads' rows are split into named product
        # groups in the page. Rows in other sections keep the section name.
        DisplayGroupMap = [ordered]@{
            'Power Apps'               = 'Power Platform'
            'Power Automate'           = 'Power Platform'
            'Power BI'                 = 'Power BI'
            'Viva Engage'              = 'Viva Engage'
            'Forms'                    = 'Forms'
            'Bookings'                 = 'Bookings'
            'Intune policies'          = 'Intune'
            'Google Workspace source'  = 'General'
            'Reporting'                = 'General'
        }
        DisplayGroupOrder = @('Identity','Exchange','OneDrive','SharePoint','Teams',
                              'Power Platform','Power BI','Viva Engage','Forms','Bookings',
                              'Intune','General')
    }
}

function Get-RowDisplayGroup {
    # Display group for a scorable matrix row: the section name, or a mapped
    # product group for 'Other workloads' rows. Throws on an unmapped row so a
    # new matrix row cannot ship without a display group.
    param([Parameter(Mandatory)][string]$Section, [Parameter(Mandatory)][string]$Item)
    if ($Section -ne 'Other workloads') { return $Section }
    $map = (Get-ComparisonConfig).DisplayGroupMap
    if ($map.Contains($Item)) { return $map[$Item] }
    throw "No display-group mapping for 'Other workloads' row '$Item' - add it to Get-ComparisonConfig."
}

# ---------------------------------------------------------------- helpers

function Get-MdLines {
    param([Parameter(Mandatory)][string]$Path)
    return [System.IO.File]::ReadAllLines($Path)
}

function Get-CheckDate {
    param([Parameter(Mandatory)][string]$Path)
    foreach ($line in (Get-MdLines -Path $Path | Select-Object -First 10)) {
        if ($line -match '^Checked:\s*(\d{4}-\d{2}-\d{2})') { return $Matches[1] }
    }
    return $null
}

function Get-SectionLines {
    # Returns the lines between '## <Name>' (prefix match) and the next '## '.
    param([ValidateNotNull()][string[]]$Lines, [Parameter(Mandatory)][string]$Name)
    $start = -1
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        if ($Lines[$i] -match ('^##\s+' + [regex]::Escape($Name))) { $start = $i + 1; break }
    }
    if ($start -lt 0) { return @() }
    $end = $Lines.Count
    for ($i = $start; $i -lt $Lines.Count; $i++) {
        if ($Lines[$i] -match '^##\s') { $end = $i; break }
    }
    return $Lines[$start..($end - 1)]
}

function Split-TableRow {
    # '| a | b |' -> @('a','b')
    param([Parameter(Mandatory)][string]$Line)
    $t = $Line.Trim()
    $t = $t.TrimStart('|').TrimEnd('|')
    return @($t.Split('|') | ForEach-Object { $_.Trim() })
}

function ConvertFrom-MatrixCell {
    # 'Partial [i1] [i2]' -> @{ Status='Partial'; Refs=@('i1','i2') }
    param([Parameter(Mandatory)][string]$Text)
    $refs = @()
    foreach ($m in [regex]::Matches($Text, '\[([a-z]+\d+)\]')) { $refs += $m.Groups[1].Value }
    $status = ([regex]::Replace($Text, '\s*\[[a-z]+\d+\]', '')).Trim()
    return [pscustomobject]@{ Status = $status; Refs = @($refs) }
}

function Read-MdFootnoteDefs {
    # Lines like '[i1] some text' -> @{ i1 = 'some text' }
    param([ValidateNotNull()][string[]]$Lines)
    $map = [ordered]@{}
    foreach ($l in $Lines) {
        if ($l -match '^\[([a-z]+\d+)\]\s*(.*)$') { $map[$Matches[1]] = $Matches[2].Trim() }
    }
    return $map
}

# ---------------------------------------------------------------- parsers

function Get-MatrixData {
    # Parses Capability-Matrix.md -> @{ sections=[...]; footnotes=@{} }
    param([Parameter(Mandatory)][string]$Path)
    $cfg = Get-ComparisonConfig
    $lines = Get-MdLines -Path $Path
    $footnotes = Read-MdFootnoteDefs -Lines $lines
    $sectionNames = @('Identity','Exchange','OneDrive','SharePoint','Teams',
                      'Other workloads','Scale')
    $sections = [System.Collections.Generic.List[object]]::new()
    foreach ($sn in $sectionNames) {
        $sl = @(Get-SectionLines -Lines $lines -Name $sn)
        # Collect table blocks: contiguous lines starting with '|'
        $tables = [System.Collections.Generic.List[object]]::new()
        $i = 0
        while ($i -lt $sl.Count) {
            if ($sl[$i].TrimStart().StartsWith('|')) {
                $block = [System.Collections.Generic.List[string]]::new()
                while ($i -lt $sl.Count -and $sl[$i].TrimStart().StartsWith('|')) {
                    $block.Add($sl[$i]); $i++
                }
                $tables.Add($block)
            } else { $i++ }
        }
        # Merge Table A + Table B rows by item name (preserving file order).
        $rows = [ordered]@{}
        foreach ($tb in $tables) {
            if ($tb.Count -lt 3) { continue }
            $hdr = Split-TableRow -Line $tb[0]
            if ($hdr[0] -ne 'Item') { continue }
            $cols = @($hdr[1..($hdr.Count - 1)])
            $isA = ($cols[0] -eq 'Native')
            $wanted = if ($isA) { $cfg.VendorsA } else { $cfg.VendorsB }
            foreach ($r in $tb[2..($tb.Count - 1)]) {
                $cells = @(Split-TableRow -Line $r)
                if ($cells.Count -lt 2) { continue }
                $item = $cells[0]
                if (-not $rows.Contains($item)) {
                    $rows[$item] = [ordered]@{}
                    foreach ($v in $cfg.VendorNames) { $rows[$item][$v] = $null }
                }
                for ($c = 1; $c -lt $cells.Count; $c++) {
                    $vname = if ($c -le $cols.Count) { $cols[$c - 1] } else { $null }
                    if ($vname -and ($wanted -contains $vname)) {
                        $rows[$item][$vname] = ConvertFrom-MatrixCell -Text $cells[$c]
                    }
                }
            }
        }
        $sections.Add([pscustomobject]@{ Name = $sn; Rows = $rows })
    }
    return [pscustomobject]@{ Sections = $sections; Footnotes = $footnotes }
}

function Get-FidelityData {
    # Parses Coverage-Ranking.md -> @{ rows=[...]; notes=@{}; groups=[...] }
    param([Parameter(Mandatory)][string]$Path)
    $cfg = Get-ComparisonConfig
    $lines = Get-MdLines -Path $Path
    $rows = [System.Collections.Generic.List[object]]::new()
    foreach ($l in $lines) {
        if ($l -match '^\|\s*(\d+)\s*\|') {
            $cells = @(Split-TableRow -Line $l)
            # cells: n, criterion, 9 vendor cells
            $vcells = [ordered]@{}
            for ($c = 0; $c -lt $cfg.VendorNames.Count; $c++) {
                $vcells[$cfg.VendorNames[$c]] =
                    ConvertFrom-MatrixCell -Text $cells[$c + 2]
            }
            $rows.Add([pscustomobject]@{
                N         = [int]$Matches[1]
                Criterion = $cells[1]
                Cells     = $vcells
            })
        }
    }
    # Notes under '### Notes and sources'
    $notes = [ordered]@{}
    $start = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^###\s+Notes and sources') { $start = $i + 1; break }
    }
    if ($start -ge 0) {
        $curId = $null; $buf = [System.Collections.Generic.List[string]]::new()
        for ($i = $start; $i -lt $lines.Count; $i++) {
            $l = $lines[$i]
            if ($l -match '^#{1,3}\s') { break }
            if ($l -match '^\*\*') {
                # '**Vendor**' heading: ends the current note, collection continues.
                if ($curId) { $notes[$curId] = (($buf -join "`n").TrimEnd()); $curId = $null }
                continue
            }
            if ($l -match '^\s*-\s+\[([a-z]+\d+)\]\s*(.*)$') {
                if ($curId) { $notes[$curId] = (($buf -join "`n").TrimEnd()) }
                $curId = $Matches[1]
                $buf = [System.Collections.Generic.List[string]]::new()
                $buf.Add($Matches[2].Trim())
            }
            elseif ($curId) { $buf.Add($l) }
        }
        if ($curId) { $notes[$curId] = (($buf -join "`n").TrimEnd()) }
    }
    # Groups: 1-6 channel, 7-13 chats, 14-16 other
    $groups = @(
        [pscustomobject]@{ Name = 'Channel posts';      Range = @(1, 6) }
        [pscustomobject]@{ Name = 'Private chats';      Range = @(7, 13) }
        [pscustomobject]@{ Name = 'Other';              Range = @(14, 16) }
    )
    return [pscustomobject]@{ Rows = $rows; Notes = $notes; Groups = $groups }
}

function Get-PricingData {
    # Parses the table under '## Packages' in Pricing.md.
    param([Parameter(Mandatory)][string]$Path)
    $lines = @(Get-SectionLines -Lines (Get-MdLines -Path $Path) -Name 'Packages')
    $rows = [System.Collections.Generic.List[object]]::new()
    $inTable = $false; $skipHeader = 0
    foreach ($l in $lines) {
        if ($l.TrimStart().StartsWith('|')) {
            if (-not $inTable) { $inTable = $true; $skipHeader = 1; continue }
            if ($skipHeader -gt 0) { $skipHeader--; continue }
            $cells = @(Split-TableRow -Line $l)
            if ($cells.Count -lt 6) { continue }
            if ($cells[0] -eq 'Vendor') { continue }
            $rows.Add([pscustomobject]@{
                Vendor   = $cells[0]; Package = $cells[1]; Price = $cells[2]
                Unit     = $cells[3]; Includes = $cells[4]; Source = $cells[5]
            })
        }
        elseif ($inTable) { break }
    }
    return $rows
}

# ---------------------------------------------------------------- html

function ConvertTo-HtmlFragment {
    # Markdown-ish text -> safe HTML fragment: encode, **b**, `code`, <url>/bare urls -> links.
    param([AllowNull()][string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $links = [System.Collections.Generic.List[string]]::new()
    $mark = {
        param($m)
        $links.Add($m.Groups[1].Value)
        return ([string][char]31 + ($links.Count - 1) + [char]30)
    }
    # Pull <url> and bare urls out first so encoding can't mangle them.
    $s = [regex]::Replace($Text, '<(https?://[^>]+)>', $mark)
    $s = [regex]::Replace($s, '(?<![\w="/&\x1F])(https?://[^\s<>"'']+)', $mark)
    $s = [System.Net.WebUtility]::HtmlEncode($s)
    $s = $s -replace '\*\*([^*]+)\*\*', '<strong>$1</strong>'
    $s = $s -replace '`([^`]+)`', '<code>$1</code>'
    $s = [regex]::Replace($s, "$([char]31)(\d+)$([char]30)", {
        param($m)
        $url = $links[[int]$m.Groups[1].Value]
        $eu = [System.Net.WebUtility]::HtmlEncode($url)
        $label = $eu
        try {
            $u = [uri]$url
            $path = $u.AbsolutePath
            if ($path.Length -gt 40) { $path = $path.Substring(0, 39) + '…' }
            $label = [System.Net.WebUtility]::HtmlEncode(($u.Host -replace '^www\.', '') + $path)
        } catch { }
        return ('<a href="{0}" title="{0}" target="_blank" rel="noopener">{1}</a>' -f $eu, $label)
    })
    return $s -replace "`r?`n", '<br>'
}

function Get-CellJson {
    param([Parameter(Mandatory)]$Cell, [Parameter(Mandatory)][System.Collections.IDictionary]$NoteMap)
    $refs = @()
    foreach ($r in $Cell.Refs) {
        if ($NoteMap.Contains($r)) { $refs += [ordered]@{ id = $r; html = ConvertTo-HtmlFragment $NoteMap[$r] } }
        else { $refs += [ordered]@{ id = $r; html = '' } }
    }
    return [ordered]@{ s = $Cell.Status; refs = $refs }
}

function New-ComparisonModel {
    # Builds the data model embedded in the HTML.
    # -TenantProfile: parsed ToolMatch.profile.json; rows keyed 'Section|Item'
    # are mapped onto model row ids and validated (unknown keys throw).
    param(
        [Parameter(Mandatory)][string]$SourceFolder,
        $TenantProfile
    )
    $cfg = Get-ComparisonConfig
    $matrixPath   = Join-Path $SourceFolder 'Capability-Matrix.md'
    $fidelityPath = Join-Path $SourceFolder 'Coverage-Ranking.md'
    $pricingPath  = Join-Path $SourceFolder 'Pricing.md'

    $mx = Get-MatrixData -Path $matrixPath
    $sectionsOut = [System.Collections.Generic.List[object]]::new()
    $infoRows = [System.Collections.Generic.List[object]]::new()
    $ri = 0
    foreach ($sec in $mx.Sections) {
        $rowsOut = [System.Collections.Generic.List[object]]::new()
        foreach ($item in $sec.Rows.Keys) {
            $isInfo = ($sec.Name -eq 'Scale') -or ($cfg.InfoRows -contains $item)
            $cells = [System.Collections.Generic.List[object]]::new()
            foreach ($v in $cfg.VendorNames) {
                $c = $sec.Rows[$item][$v]
                if ($null -eq $c) { $cells.Add([ordered]@{ s = ''; refs = @() }) }
                else { $cells.Add((Get-CellJson -Cell $c -NoteMap $mx.Footnotes)) }
            }
            $rowId = 'r' + $ri; $ri++
            $dgroup = if (-not $isInfo) { Get-RowDisplayGroup -Section $sec.Name -Item $item } else { $null }
            $entry = [ordered]@{ id = $rowId; item = $item; scorable = (-not $isInfo); group = $dgroup; cells = @($cells) }
            $rowsOut.Add($entry)
            if ($isInfo) {
                $infoRows.Add([ordered]@{ id = $rowId; item = $item; section = $sec.Name; cells = @($cells) })
            }
        }
        $sectionsOut.Add([ordered]@{ name = $sec.Name; rows = @($rowsOut) })
    }

    $fd = Get-FidelityData -Path $fidelityPath
    $frows = [System.Collections.Generic.List[object]]::new()
    foreach ($fr in $fd.Rows) {
        $cells = [System.Collections.Generic.List[object]]::new()
        foreach ($v in $cfg.VendorNames) {
            $cells.Add((Get-CellJson -Cell $fr.Cells[$v] -NoteMap $fd.Notes))
        }
        $grp = 'Other'
        if ($fr.N -le 6) { $grp = 'Channel posts' } elseif ($fr.N -le 13) { $grp = 'Private chats' }
        $frows.Add([ordered]@{
            id = 'f' + $fr.N; n = $fr.N; criterion = $fr.Criterion; group = $grp; cells = @($cells)
        })
    }

    $pricing = [System.Collections.Generic.List[object]]::new()
    foreach ($p in (Get-PricingData -Path $pricingPath)) {
        $pricing.Add([ordered]@{
            vendor = $p.Vendor; package = $p.Package; price = $p.Price
            unit = $p.Unit; includes = (ConvertTo-HtmlFragment $p.Includes)
            source = (ConvertTo-HtmlFragment $p.Source)
        })
    }

    # --- Indicative-license-cost formulas (source: Pricing.md, "Indicative tool cost").
    #     kind: 'users'  -> price per migrated user
    #           'flat'   -> fixed yearly figure
    #           'bundles'-> ceil(users/unit) * price
    #           'spogb'  -> ceil(gb/100) * price added on top of the user part
    #           'tiers'  -> list of fixed tier prices shown as a range
    #           'quote'  -> no public price
    $calc = [ordered]@{
        'Native'      = [ordered]@{ kind = 'userPlusGb'; user = 15; gb = 48
            label = 'users × 15 + ceil(GB / 100) × 48'
            note  = 'SharePoint part requires an Enterprise Agreement; covers user workloads only.' }
        'ShareGate'   = [ordered]@{ kind = 'flat'; price = 9995
            label = '9,995 flat per year (Pro)'
            note  = 'Ultimate (quote) for 20+ activations.' }
        'Quest ODM'   = [ordered]@{ kind = 'quote'; label = 'Quote'; note = 'Per migrated source account, tiered.' }
        'AvePoint Fly'= [ordered]@{ kind = 'quote'; label = 'Quote'; note = 'Per user seat/site.' }
        'BitTitan'    = [ordered]@{ kind = 'users'; price = 60
            label = 'users × 60'
            note  = 'Tenant Migration Bundle; Teams or 100 GB shared documents per license.' }
        'Cloudiway'   = [ordered]@{ kind = 'bundles'; per = 20; price = 580
            label = 'ceil(users / 20) × 580'
            note  = 'Tenant Migration bundle of 20 licenses.' }
        'CloudM'      = [ordered]@{ kind = 'quote'; label = 'Quote'; note = 'Per mailbox / user / 100 GB.' }
        'Saketa'      = [ordered]@{ kind = 'range'; low = 2499; high = 4499
            label = '2,499-4,499 per operator per year'
            note  = 'No user dependency; 1 PC per key.' }
        'Apps4.Pro'   = [ordered]@{ kind = 'tiers'; prices = @(5995, 8995, 17995)
            label = '5,995 / 8,995 / 17,995 per year'
            note  = 'Caps on Forms, Viva Engage, Power Automate, Power BI, Planner Premium.' }
    }

    # ---- optional tenant profile (customer output only)
    $profileOut = $null
    if ($TenantProfile) {
        $byKey = @{}
        foreach ($sec in $sectionsOut) {
            foreach ($r in $sec.rows) { if ($r.scorable) { $byKey["$($sec.name)|$($r.item)"] = $r.id } }
        }
        $prows = [ordered]@{}
        foreach ($prop in $TenantProfile.rows.PSObject.Properties) {
            $key = $prop.Name
            if (-not $byKey.Contains($key)) {
                throw "Tenant profile row '$key' does not match a scorable Capability-Matrix row"
            }
            $prows[$byKey[$key]] = $prop.Value
        }
        $fids = [System.Collections.Generic.List[string]]::new()
        $fvalid = @{}
        foreach ($fr in $frows) { $fvalid[[int]$fr.n] = $fr.id }
        foreach ($n in $TenantProfile.fidSel) {
            if ($fvalid.Contains([int]$n)) { $fids.Add($fvalid[[int]$n]) }
        }
        $profileOut = [ordered]@{
            tenant           = $TenantProfile.tenant
            concealedReports = [bool]$TenantProfile.concealedReports
            rows             = $prows
            fidSel           = @($fids)
            pricing          = $TenantProfile.pricing
        }
    }

    $dates = [ordered]@{}
    foreach ($f in @('Capability-Matrix.md','Coverage-Ranking.md','Pricing.md')) {
        $dates[$f] = Get-CheckDate -Path (Join-Path $SourceFolder $f)
    }

    return [ordered]@{
        vendors     = $cfg.VendorNames
        vendorFiles = $cfg.Vendors
        checkDates  = $dates
        sections    = $sectionsOut
        infoRows    = $infoRows
        fidelity    = [ordered]@{ rows = $frows; groups = @('Channel posts','Private chats','Other') }
        groupOrder  = $cfg.DisplayGroupOrder
        pricing     = $pricing
        calc        = $calc
        profile     = $profileOut
    }
}

function New-ComparisonHtml {
    param([Parameter(Mandatory)]$Model)
    $json = ($Model | ConvertTo-Json -Depth 20 -Compress -EscapeHandling EscapeHtml)
    $tpl = Get-Content -Raw (Join-Path $PSScriptRoot 'SaaSComparison.Template.html')
    return $tpl.Replace('/*__DATA_JSON__*/', $json)
}

# ---------------------------------------------------------------- main

$tenantProfile = $null
if ($TenantProfilePath) {
    Import-Module (Join-Path $PSScriptRoot 'Common.psm1') -Force
    Assert-CustomerDataPath -Path $OutputPath
    if (-not (Test-Path $TenantProfilePath)) { throw "Tenant profile not found: $TenantProfilePath" }
    $tenantProfile = Get-Content -Raw $TenantProfilePath | ConvertFrom-Json
}

$model = New-ComparisonModel -SourceFolder $SourceFolder -TenantProfile $tenantProfile
$html  = New-ComparisonHtml -Model $model
# Deterministic output: LF endings, UTF-8 without BOM.
$html  = $html -replace "`r`n", "`n"
[System.IO.File]::WriteAllText($OutputPath, $html, [System.Text.UTF8Encoding]::new($false))
Write-Host "Wrote $OutputPath"
