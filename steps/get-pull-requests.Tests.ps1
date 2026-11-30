# Tests for steps/get-pull-requests.ps1.
#
# `gh` is replaced by a function that answers from a list of pull requests, so
# no test reaches GitHub. version-directive.ps1 runs for real and reads the
# same list.

BeforeAll {
    $script:Step = Join-Path $PSScriptRoot 'get-pull-requests.ps1'

    # The repository `gh` answers for. Global, because the step and
    # version-directive.ps1 call `gh` from their own script scopes.
    function Set-Repository ([string]$Default = 'main', [object[]]$PullRequests) {
        $global:GetPullRequestsTest = @{
            Default = $Default
            Collaborators = @(
                @{ login = 'writer'; permissions = @{ push = $true } },
                @{ login = 'reviewer'; permissions = @{ push = $true } }
            )
            PullRequests = $PullRequests
        }
    }

    function New-PullRequest {
        param (
            [int]$Number,
            [string]$Base,
            [bool]$Draft = $false,
            [string]$Author = 'writer',
            [object[]]$Reviews = @(),
            [string]$CommitMessage = 'BUILD: A change',
            # Who applied the label that agrees a version bump, if anyone.
            [string]$BumpAgreedBy
        )
        @{
            number = $Number
            isDraft = $Draft
            baseRefName = $Base
            author = @{ login = $Author }
            reviewRequests = @()
            latestReviews = $Reviews
            commits = @(@{ oid = 'abc123'; messageHeadline = $CommitMessage; messageBody = '' })
            timeline = @($BumpAgreedBy | Where-Object { $_ } | ForEach-Object {
                @{ event = 'labeled'; actor = @{ login = $_ }; label = @{ name = 'version bump approved' } }
            })
        }
    }

    function gh {
        $test = $global:GetPullRequestsTest
        $arguments = @($args)
        if ($arguments[0] -eq 'api' -and $arguments[1] -eq '/repos/org/demo/collaborators') {
            return ConvertTo-Json -InputObject $test.Collaborators -Depth 5
        }
        if ($arguments[0] -eq 'api' -and $arguments[1] -eq 'repos/org/demo') {
            return ConvertTo-Json -InputObject @{ default_branch = $test.Default }
        }
        if ($arguments[0] -eq 'api' -and $arguments[1] -match '^repos/org/demo/issues/(\d+)/timeline$') {
            $pr = $test.PullRequests | Where-Object { "$($_.number)" -eq $Matches[1] }
            return ConvertTo-Json -InputObject @($pr.timeline) -Depth 5
        }
        if ($arguments[0] -eq 'pr' -and $arguments[1] -eq 'list') {
            # The step asks for the numbers of the pull requests into one base
            # that are not drafts.
            $base = $arguments[[array]::IndexOf($arguments, '-B') + 1]
            return $test.PullRequests |
                Where-Object { -not $_.isDraft -and $_.baseRefName -ceq $base } |
                ForEach-Object { "$($_.number)" }
        }
        if ($arguments[0] -eq 'pr' -and $arguments[1] -eq 'view') {
            $id = $arguments | Where-Object { "$_" -match '^\d+$' } | Select-Object -First 1
            $pr = $test.PullRequests | Where-Object { "$($_.number)" -eq "$id" }
            return ConvertTo-Json -InputObject $pr -Depth 5
        }
        throw "Unexpected call: gh $args"
    }

    # Runs the step and returns the ids it selected and everything it wrote,
    # including the lines written with Write-Host.
    function Invoke-Step ([string]$Branch) {
        $output = & $script:Step -RepoName demo -OrgName org -Branch $Branch `
            -SetVariable Selected 6>&1 | Out-String
        return [pscustomobject]@{ Ids = @($Selected); Output = $output }
    }
}

AfterAll {
    Remove-Variable -Name GetPullRequestsTest -Scope Global -ErrorAction SilentlyContinue
}

Describe 'get-pull-requests.ps1' {
    It 'skips a ready pull request into main with no review request, and says why' {
        Set-Repository -PullRequests @(New-PullRequest -Number 5 -Base main)
        $result = Invoke-Step -Branch main
        $result.Ids | Should -Be @(0)
        $result.Output | Should -Match "Skipping PR 5: it merges into 'main', which needs a person to merge it"
    }

    It 'selects a ready pull request into rc with no review request, as before' {
        Set-Repository -PullRequests @(New-PullRequest -Number 6 -Base rc)
        (Invoke-Step -Branch rc).Ids | Should -Be @('6')
    }

    It 'skips a pull request into main even when someone with write access approved it' {
        $approved = @(@{ state = 'APPROVED'; author = @{ login = 'reviewer' } })
        Set-Repository -PullRequests @(New-PullRequest -Number 7 -Base main -Reviews $approved)
        $result = Invoke-Step -Branch main
        $result.Ids | Should -Be @(0)
        $result.Output | Should -Match "Skipping PR 7: it merges into 'main'"
    }

    It 'skips a pull request into the default branch when that is not main' {
        Set-Repository -Default master -PullRequests @(New-PullRequest -Number 8 -Base master)
        $result = Invoke-Step -Branch master
        $result.Ids | Should -Be @(0)
        $result.Output | Should -Match "Skipping PR 8: it merges into 'master'"
    }

    It 'still selects a pull request into rc approved by someone with write access' {
        $approved = @(@{ state = 'APPROVED'; author = @{ login = 'reviewer' } })
        Set-Repository -PullRequests @(New-PullRequest -Number 9 -Base rc -Author outsider -Reviews $approved)
        (Invoke-Step -Branch rc).Ids | Should -Be @('9')
    }

    It 'skips a pull request into rc that asks for a new minor version nobody else agreed' {
        $message = "BUILD: A change`n`n+semver: minor"
        Set-Repository -PullRequests @(New-PullRequest -Number 10 -Base rc -CommitMessage $message)
        $result = Invoke-Step -Branch rc
        $result.Ids | Should -Be @(0)
        $result.Output | Should -Match 'Skipping PR 10: version bump not agreed by a second person'
    }

    It 'selects a pull request into rc that asks for a new minor version someone else agreed' {
        $message = "BUILD: A change`n`n+semver: minor"
        Set-Repository -PullRequests @(
            New-PullRequest -Number 11 -Base rc -CommitMessage $message -BumpAgreedBy reviewer)
        (Invoke-Step -Branch rc).Ids | Should -Be @('11')
    }
}
