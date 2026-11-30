# Tests for actions/create-pr/create-pr.ps1.
#
# `git` and `gh` are replaced by functions that answer for one change and one
# new pull request and record whether auto-merge was asked for, so no test
# reaches a repository or GitHub.

BeforeAll {
    $script:Step = Join-Path $PSScriptRoot 'create-pr.ps1'

    # The pull request `gh` creates, and the repository's default branch.
    # Global, because the step calls `git` and `gh` from its own script scope.
    function Set-PullRequest ([string]$Base, [string]$Default = 'main') {
        $global:CreatePrTest = @{ Base = $Base; Default = $Default; AutoMerge = $false }
    }

    function git {
        if ($args[0] -eq 'status') { return ' M packages.lock.json' }
        if ($args[0] -eq 'branch') { return 'package-update/branch' }
    }

    function gh {
        $test = $global:CreatePrTest
        $url = 'https://github.com/org/demo/pull/9'
        if ($args[0] -eq 'pr' -and $args[1] -eq 'list') { return '0' }
        if ($args[0] -eq 'pr' -and $args[1] -eq 'create') { return $url }
        if ($args[0] -eq 'pr' -and $args[1] -eq 'view' -and $args[2] -eq $url) {
            return $test.Base
        }
        if ($args[0] -eq 'repo' -and $args[1] -eq 'view') { return $test.Default }
        if ($args[0] -eq 'pr' -and $args[1] -eq 'merge' -and $args[2] -eq '--auto') {
            $test.AutoMerge = $true
            return
        }
        throw "Unexpected call: gh $args"
    }

    function Invoke-Step ([string]$To, [switch]$AutoMerge) {
        & $script:Step -Title 'Update packages' -To $To -AutoMerge:$AutoMerge 6>&1 |
            Out-String
    }
}

AfterAll {
    Remove-Variable -Name CreatePrTest -Scope Global -ErrorAction SilentlyContinue
}

Describe 'create-pr.ps1' {
    It 'enables auto-merge on a pull request into rc' {
        Set-PullRequest -Base rc
        Invoke-Step -To rc -AutoMerge | Should -Match 'Enabling auto-merge'
        $global:CreatePrTest.AutoMerge | Should -BeTrue
    }

    It 'never enables auto-merge on a pull request into main, and says why' {
        Set-PullRequest -Base main
        Invoke-Step -To main -AutoMerge |
            Should -Match "merges into 'main', which needs a person to merge it"
        $global:CreatePrTest.AutoMerge | Should -BeFalse
    }

    It 'never enables auto-merge on a pull request into the default branch when that is not main' {
        Set-PullRequest -Base master -Default master
        Invoke-Step -To master -AutoMerge |
            Should -Match "merges into 'master', which needs a person to merge it"
        $global:CreatePrTest.AutoMerge | Should -BeFalse
    }

    It 'enables no auto-merge when not asked to' {
        Set-PullRequest -Base rc
        Invoke-Step -To rc | Out-Null
        $global:CreatePrTest.AutoMerge | Should -BeFalse
    }
}
