BeforeAll {
    $script:Tool = Join-Path $PSScriptRoot '..\tools\New-SaaSComparisonHtml.ps1'
    $script:Data = Join-Path $PSScriptRoot '..\_SaaS-Migration-Tools'

    # AST-load the parser functions; the main body never runs.
    $ast = [System.Management.Automation.Language.Parser]::ParseFile(
        $script:Tool, [ref]$null, [ref]$null)
    $names = @('Get-ComparisonConfig','Get-MdLines','Get-CheckDate','Get-SectionLines','Split-TableRow',
               'ConvertFrom-MatrixCell','Read-MdFootnoteDefs','Get-MatrixData',
               'Get-FidelityData','Get-PricingData')
    $defs = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) |
        Where-Object { $names -contains $_.Name }
    foreach ($d in $defs) { . ([ScriptBlock]::Create($d.Extent.Text)) }

    $script:Mx = Get-MatrixData -Path (Join-Path $script:Data 'Capability-Matrix.md')
    $script:Fd = Get-FidelityData -Path (Join-Path $script:Data 'Coverage-Ranking.md')
    $script:Pk = Get-PricingData -Path (Join-Path $script:Data 'Pricing.md')
    $script:Vendors = @('Native','ShareGate','Quest ODM','AvePoint Fly','BitTitan',
                        'Cloudiway','CloudM','Saketa','Apps4.Pro')
    $script:InfoRows = @('Licensing model','Deployment','Required permissions')
    $script:WorkSections = @('Identity','Exchange','OneDrive','SharePoint','Teams','Other workloads')
}

Describe 'Capability-Matrix parser' {
    It 'finds 60 scorable rows across 6 workload sections' {
        $n = 0
        foreach ($sn in $script:WorkSections) {
            $sec = $script:Mx.Sections | Where-Object Name -eq $sn
            $sec | Should -Not -BeNullOrEmpty
            foreach ($item in $sec.Rows.Keys) {
                if ($script:InfoRows -notcontains $item) { $n++ }
            }
        }
        $n | Should -Be 60
    }
    It 'every Other workloads row has a display-group mapping' {
        $map = (Get-ComparisonConfig).DisplayGroupMap
        $sec = $script:Mx.Sections | Where-Object Name -eq 'Other workloads'
        foreach ($item in $sec.Rows.Keys) {
            if ($script:InfoRows -contains $item) { continue }
            $map.Contains($item) | Should -Be $true -Because "$item needs a DisplayGroupMap entry"
        }
    }
    It 'every scorable cell has 9 vendors and a known status' {
        foreach ($sn in $script:WorkSections) {
            $sec = $script:Mx.Sections | Where-Object Name -eq $sn
            foreach ($item in $sec.Rows.Keys) {
                if ($script:InfoRows -contains $item) { continue }
                $row = $sec.Rows[$item]
                $row.Keys.Count | Should -Be 9
                foreach ($v in $script:Vendors) {
                    $row[$v] | Should -Not -BeNullOrEmpty
                    $row[$v].Status | Should -BeIn @('Yes','Partial','No','Not documented','n/a')
                }
            }
        }
    }
    It 'n/a appears only on Native / Teams / Reactions' {
        foreach ($sn in $script:WorkSections) {
            $sec = $script:Mx.Sections | Where-Object Name -eq $sn
            foreach ($item in $sec.Rows.Keys) {
                foreach ($v in $script:Vendors) {
                    if ($sec.Rows[$item][$v] -and $sec.Rows[$item][$v].Status -eq 'n/a') {
                        "$sn / $item / $v" | Should -Be 'Teams / Reactions / Native'
                    }
                }
            }
        }
    }
    It 'every footnote id referenced in matrix cells resolves' {
        $missing = [System.Collections.Generic.List[string]]::new()
        foreach ($sec in $script:Mx.Sections) {
            foreach ($item in $sec.Rows.Keys) {
                foreach ($v in $script:Vendors) {
                    $c = $sec.Rows[$item][$v]
                    if (-not $c) { continue }
                    foreach ($r in $c.Refs) {
                        if (-not $script:Mx.Footnotes.Contains($r)) {
                            $missing.Add("$($sec.Name) / $item / $v -> $r")
                        }
                    }
                }
            }
        }
        $missing | Should -Be @()
    }
}

Describe 'Coverage-Ranking parser' {
    It 'finds 16 fidelity rows with 9 cells each' {
        $script:Fd.Rows.Count | Should -Be 16
        foreach ($r in $script:Fd.Rows) { $r.Cells.Keys.Count | Should -Be 9 }
    }
    It 'every fidelity note id referenced in cells resolves' {
        $missing = [System.Collections.Generic.List[string]]::new()
        foreach ($r in $script:Fd.Rows) {
            foreach ($v in $script:Vendors) {
                foreach ($ref in $r.Cells[$v].Refs) {
                    if (-not $script:Fd.Notes.Contains($ref)) {
                        $missing.Add("$($r.N) / $v -> $ref")
                    }
                }
            }
        }
        $missing | Should -Be @()
    }
    It 'groups criteria into channel/chat/other' {
        ($script:Fd.Rows | Where-Object { $_.N -le 6 }).Count | Should -Be 6
        ($script:Fd.Rows | Where-Object { $_.N -ge 7 -and $_.N -le 13 }).Count | Should -Be 7
        ($script:Fd.Rows | Where-Object { $_.N -ge 14 }).Count | Should -Be 3
    }
}

Describe 'Pricing parser' {
    It 'every matrix vendor has at least one pricing row' {
        foreach ($v in $script:Vendors) {
            @($script:Pk | Where-Object Vendor -eq $v).Count | Should -BeGreaterOrEqual 1
        }
    }
}

Describe 'Generated HTML' {
    It 'contains no external scripts, links or imports' {
        $h = Get-Content -Raw (Join-Path $script:Data 'comparison.html')
        $h | Should -Not -Match '<script[^>]+src='
        $h | Should -Not -Match '<link[^>]+https?://'
        $h | Should -Not -Match '@import'
    }
    It 'has no link text longer than 80 characters' {
        $h = Get-Content -Raw (Join-Path $script:Data 'comparison.html')
        $long = [regex]::Matches($h, '>([^<]{81,})</a>')
        $long.Count | Should -Be 0
    }
    It 'regeneration is byte-identical to the committed file' {
        $out = Join-Path $TestDrive 'comparison.html'
        $null = & pwsh -NoProfile -File $script:Tool -OutputPath $out 2>$null
        $new = [System.IO.File]::ReadAllText($out) -replace "`r`n", "`n"
        $cur = (Get-Content -Raw (Join-Path $script:Data 'comparison.html')) -replace "`r`n", "`n"
        $new | Should -Be $cur
    }
}
