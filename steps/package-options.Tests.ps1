# Tests for steps/package-options.ps1. Run with:
# Invoke-Pester ./steps/package-options.Tests.ps1
#
# The entries are read from JSON, as nightly-publish.configure.ps1 reads
# ci/options.json.

BeforeAll {
    $script:Step = Join-Path $PSScriptRoot 'package-options.ps1'
    $script:Performance = Join-Path $PSScriptRoot 'performance-options.ps1'

    function Get-Entries {
        '[
            {"Name": "Windows_x64", "PackageRequirement": true, "RunPerformance": true, "Image": "windows-latest"},
            {"Name": "Windows_x86", "PackageRequirement": true, "Image": "windows-latest"},
            {"Name": "Windows_x64_Debug", "Image": "windows-latest"},
            {"Name": "Ubuntu_x64", "PackageRequirement": true, "RunPerformance": true, "Image": "ubuntu-latest"}
        ]' | ConvertFrom-Json
    }
}

Describe 'package-options.ps1' {

    It 'keeps only the entries that build packages, each with the version' {
        $json = & $script:Step -Options (Get-Entries) -Version '4.6.3'
        $kept = @($json | ConvertFrom-Json)
        $kept.Name | Should -Be @('Windows_x64', 'Windows_x86', 'Ubuntu_x64')
        $kept.Version | Should -Be @('4.6.3', '4.6.3', '4.6.3')
    }

    It 'gives the JSON on one line, for a job matrix' {
        $json = & $script:Step -Options (Get-Entries) -Version '4.6.3'
        @($json).Count | Should -Be 1
        $json | Should -Not -Match "`n"
    }

    It 'gives one entry that builds nothing when none builds a package' {
        $entries = @(Get-Entries | Where-Object Name -eq 'Windows_x64_Debug')
        $kept = @(& $script:Step -Options $entries -Version '1.0.0' -BuildPlatform 'windows-latest' | ConvertFrom-Json)
        $kept.Count | Should -Be 1
        $kept[0].Name | Should -Be 'No Prebuild'
        $kept[0].PackageRequirement | Should -BeFalse
        $kept[0].Image | Should -Be 'windows-latest'
    }

    It 'gives one entry that builds nothing for an empty ci/options.json' {
        $kept = @(& $script:Step -Options ('' | ConvertFrom-Json) -Version '1.0.0' | ConvertFrom-Json)
        $kept.Name | Should -Be @('No Prebuild')
        $kept[0].Image | Should -Be 'ubuntu-latest'
    }

    It 'can be given the same entries twice, as configure does with Only' {
        $entries = Get-Entries
        $tested = @(& $script:Performance -Options $entries -Performance Only)
        $first = & $script:Step -Options $tested -Version '4.6.3' | ConvertFrom-Json
        $second = & $script:Step -Options $entries -Version '4.6.3' | ConvertFrom-Json
        $first.Name | Should -Be @('Windows_x64', 'Ubuntu_x64')
        $second.Name | Should -Be @('Windows_x64', 'Windows_x86', 'Ubuntu_x64')
        ($second | Where-Object Name -eq 'Windows_x86').RunPerformance | Should -BeNullOrEmpty
    }
}
