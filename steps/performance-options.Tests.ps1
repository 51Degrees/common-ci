# Tests for steps/performance-options.ps1. Run with:
# Invoke-Pester ./steps/performance-options.Tests.ps1
#
# The entries are read from JSON, as nightly-publish.configure.ps1 reads
# ci/options.json.

BeforeAll {
    $script:Step = Join-Path $PSScriptRoot 'performance-options.ps1'

    function Get-Entries {
        '[
            {"Name": "fast", "PackageRequirement": true, "RunPerformance": true},
            {"Name": "plain", "PackageRequirement": true},
            {"Name": "off", "PackageRequirement": true, "RunPerformance": false}
        ]' | ConvertFrom-Json
    }
}

Describe 'performance-options.ps1' {

    It 'keeps every entry as it is by default' {
        $kept = @(& $script:Step -Options (Get-Entries))
        $kept.Name | Should -Be @('fast', 'plain', 'off')
        $kept[0].RunPerformance | Should -BeTrue
    }

    It 'keeps only the entries that run the performance tests with Only' {
        $kept = @(& $script:Step -Options (Get-Entries) -Performance Only)
        $kept.Name | Should -Be @('fast')
        $kept[0].RunPerformance | Should -BeTrue
    }

    It 'keeps every entry with the performance tests off with None' {
        $kept = @(& $script:Step -Options (Get-Entries) -Performance None)
        $kept.Name | Should -Be @('fast', 'plain', 'off')
        $kept | Where-Object RunPerformance | Should -BeNullOrEmpty
    }

    It 'leaves nothing when no entry runs the performance tests with Only' {
        $entries = @(Get-Entries | Where-Object Name -ne 'fast')
        @(& $script:Step -Options $entries -Performance Only) |
            Should -BeNullOrEmpty
    }

    It 'gives nothing for an empty ci/options.json' {
        @(& $script:Step -Options ('' | ConvertFrom-Json) -Performance Only) |
            Should -BeNullOrEmpty
        @(& $script:Step -Options ('' | ConvertFrom-Json)) | Should -BeNullOrEmpty
    }

    It 'refuses any other choice' {
        { & $script:Step -Options (Get-Entries) -Performance Some } |
            Should -Throw
    }
}
