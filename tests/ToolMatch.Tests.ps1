# Tests for 00-Assessment/New-ToolMatchReport.ps1 + the -TenantProfilePath path in
# tools/New-SaaSComparisonHtml.ps1. Synthetic contoso fixture in TestDrive only -
# no real tenant data.

BeforeAll {
    $script:Repo = Split-Path -Parent $PSScriptRoot
    $script:ToolScript = Join-Path $script:Repo '00-Assessment\New-ToolMatchReport.ps1'
    $script:GenScript  = Join-Path $script:Repo 'tools\New-SaaSComparisonHtml.ps1'
    $script:MapPath    = Join-Path $script:Repo 'tools\ToolMatch.WorkloadMap.psd1'
    $script:Map        = Import-PowerShellDataFile $script:MapPath

    # AST-load the report functions (main body never runs) and the matrix parser.
    $ast = [System.Management.Automation.Language.Parser]::ParseFile(
        $script:ToolScript, [ref]$null, [ref]$null)
    $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) |
        ForEach-Object { . ([ScriptBlock]::Create($_.Extent.Text)) }
    $gast = [System.Management.Automation.Language.Parser]::ParseFile(
        $script:GenScript, [ref]$null, [ref]$null)
    $gnames = @('Get-ComparisonConfig','Get-MatrixData','Get-MdLines','Get-SectionLines',
                'Split-TableRow','ConvertFrom-MatrixCell','Read-MdFootnoteDefs')
    $gast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) |
        Where-Object { $gnames -contains $_.Name } |
        ForEach-Object { . ([ScriptBlock]::Create($_.Extent.Text)) }
    $script:Mx = Get-MatrixData -Path (Join-Path $script:Repo '_SaaS-Migration-Tools\Capability-Matrix.md')

    # Synthetic inventory fixture (contoso; no real data).
    $script:Inv = Join-Path $TestDrive 'inv'
    $att = Join-Path $script:Inv 'attachments'
    $null = New-Item -ItemType Directory -Path $att -Force
    $summary = [ordered]@{
        tenantName  = 'Contoso Ltd'
        collectedAt = '2026-12-08T10:00:00Z'
        metrics     = [ordered]@{
            tenantDisplayName = 'Contoso Ltd'
            memberCount = 100; syncedUserCount = 10; guestCount = 5
            groupsByType = @{ Security = 4; MailEnabledSecurity = 1; Microsoft365 = 6 }
            distributionGroupCount = 3; dynamicDistributionGroupCount = 0
            entraDeviceCount = 12
            mailboxesByType = @{ UserMailbox = 80; SharedMailbox = 5; RoomMailbox = 2; EquipmentMailbox = 0 }
            archiveMailboxCount = 2; autoExpandingArchiveCount = 0; auxArchiveMailboxCount = 0
            publicFoldersEnabled = $false
            mailboxesWithHolds = 0; holdsUnknown = $false
            oneDriveCount = 80; sharePointSiteCount = 40
            teamCount = 0; standardChannelCount = 0; privateChannelCount = 0; sharedChannelCount = 0
            teamsCustomAppCount = 0; plannerPlanCount = 7
            powerAppCount = 2; powerAutomateFlowCount = 15
            bookingsMailboxCount = 1
            intunePoliciesByType = @{ DeviceCompliance = 3; DeviceConfiguration = 5 }
            licensedCount = 90; sharePointTotalGB = 120.4
            concealedReports = $false
        }
        skippedSections = @{ PowerBI = 'Module MicrosoftPowerBIMgmt not available' }
    }
    $summary | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $script:Inv 'summary.json') -Encoding utf8
    Set-Content (Join-Path $att 'UsageTeamsActivityD180.csv') -Encoding utf8 -Value @(
        '"User Principal Name","Team Chat Message Count","Private Chat Message Count","Meeting Count"',
        '"u1@contoso.com","10","1500","5"')
    Set-Content (Join-Path $att 'Collectors.csv') -Encoding utf8 -Value @(
        '"Collector","Completeness"',
        '"PlannerPlans","Partial"')
    Set-Content (Join-Path $att 'Licenses.csv') -Encoding utf8 -Value @(
        '"SkuPartNumber","ConsumedUnits"',
        '"SPB","80"')
    Set-Content (Join-Path $att 'MailboxPermissions.csv') -Encoding utf8 -Value '"Mailbox","User"'
    Set-Content (Join-Path $att 'SendAsPermissions.csv') -Encoding utf8 -Value '"Mailbox","User"'

    $script:Evidence = Get-TenantEvidence -InventoryPath $script:Inv
    $script:Profile  = New-TenantProfile -Evidence $script:Evidence -WorkloadMap $script:Map -Summary $summary
}

Describe 'WorkloadMap vs Capability-Matrix' {
    It 'every scorable matrix row has a WorkloadMap key and there are no orphans' {
        $work = @('Identity','Exchange','OneDrive','SharePoint','Teams','Other workloads')
        $info = @('Licensing model','Deployment','Required permissions')
        $keys = [System.Collections.Generic.List[string]]::new()
        foreach ($sn in $work) {
            $sec = $script:Mx.Sections | Where-Object Name -eq $sn
            foreach ($item in $sec.Rows.Keys) {
                if ($info -notcontains $item) { $keys.Add("$sn|$item") }
            }
        }
        $keys.Count | Should -Be 60
        foreach ($k in $keys) {
            $script:Map.Rows.Contains($k) | Should -Be $true -Because "matrix row '$k' needs a WorkloadMap entry"
        }
        foreach ($k in $script:Map.Rows.Keys) {
            $keys | Should -Contain $k -Because "WorkloadMap key '$k' has no matching matrix row"
        }
    }
}

Describe 'Get-TenantEvidence + New-TenantProfile' {
    It 'teamCount 0 -> Team structure/settings NotUsed' {
        $script:Profile.rows['Teams|Team structure/settings'].status | Should -Be 'NotUsed'
    }
    It 'privateChatMessages 1500 -> 1:1 chats weight 2; 12000 -> weight 3' {
        $script:Profile.rows['Teams|1:1 chats'].weight | Should -Be 2
        $ev2 = [ordered]@{}
        foreach ($k in $script:Evidence.Keys) { $ev2[$k] = $script:Evidence[$k] }
        $ev2['privateChatMessages'] = [pscustomobject]@{ Count = 12000; Unknown = $false; Reason = $null }
        $p2 = New-TenantProfile -Evidence $ev2 -WorkloadMap $script:Map -Summary (Get-Content -Raw (Join-Path $script:Inv 'summary.json') | ConvertFrom-Json)
        $p2.rows['Teams|1:1 chats'].weight | Should -Be 3
    }
    It 'missing powerBiWorkspaceCount + skippedSections.PowerBI -> Power BI Unknown' {
        $r = $script:Profile.rows['Other workloads|Power BI']
        $r.status | Should -Be 'Unknown'
        $r.reason | Should -Match 'PowerBI'
    }
    It 'missing UsageYammer.csv -> Viva Engage Unknown (not NotUsed)' {
        $script:Profile.rows['Other workloads|Viva Engage'].status | Should -Be 'Unknown'
    }
    It 'Google Workspace source is Excluded and NoSignal rows are Unknown' {
        $script:Profile.rows['Other workloads|Google Workspace source'].status | Should -Be 'Excluded'
        $script:Profile.rows['SharePoint|Workflows'].status | Should -Be 'Unknown'
        $script:Profile.rows['Teams|OneNote'].status | Should -Be 'Unknown'
    }
    It 'PlannerPlans collector Partial -> Planner Unknown' {
        $r = $script:Profile.rows['Teams|Planner']
        $r.status | Should -Be 'Unknown'
        $r.reason | Should -Match 'undercount'
    }
    It 'weight math on a hand-built map: Fixed in use -> weight, count 0 -> NotUsed' {
        $tiny = @{ Rows = [ordered]@{
            'A|Row1' = @{ Evidence = 'e1'; Unit = 'x'; Fixed = 2 }
            'B|Row2' = @{ Evidence = 'e2'; Unit = 'x'; High = 10; Critical = 100 }
        }; Fidelity = @{} }
        $ev = [ordered]@{
            e1 = [pscustomobject]@{ Count = 5; Unknown = $false; Reason = $null }
            e2 = [pscustomobject]@{ Count = 0; Unknown = $false; Reason = $null }
            '_flags' = [pscustomobject]@{ concealedReports = $false }
        }
        $p = New-TenantProfile -Evidence $ev -WorkloadMap $tiny -Summary @{ metrics = @{}; collectedAt = 'x' }
        $p.rows['A|Row1'].status | Should -Be 'InUse'
        $p.rows['A|Row1'].weight | Should -Be 2
        $p.rows['B|Row2'].status | Should -Be 'NotUsed'
        $p.rows['B|Row2'].weight | Should -Be 0
        # match % formula: only InUse rows count -> 100% on a Yes, 0% on a No
        $inUse = @('A|Row1'); $cell = 'Yes'
        $sc = @{ Yes = 1; Partial = 0.5 }
        $pct = 100 * (($inUse | ForEach-Object { $p.rows[$_].weight * $sc[$cell] }) | Measure-Object -Sum).Sum /
                    (($inUse | ForEach-Object { $p.rows[$_].weight }) | Measure-Object -Sum).Sum
        $pct | Should -Be 100
    }
    It 'profile contains no tenantId or domain fields' {
        $json = $script:Profile | ConvertTo-Json -Depth 6
        $json | Should -Not -Match 'tenantId'
        $json | Should -Not -Match '"domain'
        @($script:Profile.tenant.Keys) | Should -Be @('name', 'collectedAt')
    }
}

Describe 'Path guards' {
    It 'report refuses an OutFile outside customers\' {
        $out = Join-Path $script:Repo 'ToolMatch-should-not-exist.html'
        { & $script:ToolScript -InventoryPath $script:Inv -OutFile $out } | Should -Throw '*customers*'
        Test-Path $out | Should -Be $false
    }
    It 'generator refuses -TenantProfilePath with output outside customers\' {
        $out = Join-Path $script:Repo 'tm-should-not-exist.html'
        { & $script:GenScript -OutputPath $out -TenantProfilePath (Join-Path $script:Inv 'p.json') } |
            Should -Throw '*customers*'
        Test-Path $out | Should -Be $false
    }
    It 'public comparison.html embeds "profile":null' {
        $h = Get-Content -Raw (Join-Path $script:Repo '_SaaS-Migration-Tools\comparison.html')
        $h | Should -Match '"profile":null'
        $h | Should -Not -Match 'Contoso Ltd'
    }
}
