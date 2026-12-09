# Tests for steps/check-pull-request-into-default.ps1.
#
# Each test builds a throwaway git repository whose first commit is the
# default branch and whose second is the pull request's merge commit, so the
# check counts the files of HEAD^1..HEAD as it does in the workflow. The exit
# code is the decision, and GITHUB_OUTPUT says whether the release check runs.

BeforeAll {
    $script:Check = Join-Path $PSScriptRoot 'check-pull-request-into-default.ps1'

    # A package with its own folder, and an unpublished one beside it.
    $script:Packages = @(
        [ordered]@{
            Name = 'device-detection'; Path = 'device-detection'
            DependsOn = @(); Ignore = @('**/*_test.go'); Publish = $true
        }
        [ordered]@{
            Name = 'tools'; Path = 'tools'; DependsOn = @(); Publish = $false
        }
    ) | ConvertTo-Json -Depth 5

    function Add-Commit([string]$Repo, [string[]]$Files) {
        foreach ($file in $Files) {
            $full = Join-Path $Repo $file
            $null = New-Item -ItemType Directory -Force (Split-Path $full)
            Add-Content -Path $full -Value ([Guid]::NewGuid())
        }
        git -C $Repo add -A
        git -C $Repo -c user.name=test -c user.email=test@example.com `
            commit --quiet --allow-empty -m 'Change'
    }

    # A repository whose default branch has the given ci/packages.json, or
    # none when it is empty, and a file under every folder the tests change,
    # with the given files changed by the pull request on top.
    function New-PullRequest([string[]]$Changed, [string]$PackagesJson) {
        $path = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid().ToString())
        git init --quiet $path
        if ($PackagesJson) {
            $null = New-Item -ItemType Directory -Force (Join-Path $path 'ci')
            Set-Content (Join-Path $path 'ci' 'packages.json') $PackagesJson
        }
        Add-Commit $path @('device-detection/engine.go', 'README.md')
        Add-Commit $path $Changed
        return $path
    }

    # Runs the check on a pull request from the given branch and repository
    # into main, and returns its exit code, output, and GITHUB_OUTPUT.
    function Invoke-Check([string]$Head, [string]$Repo,
            [string]$HeadRepository = '51Degrees/example',
            [string]$Base = 'main', [switch]$PublishesPackages) {
        $env:GITHUB_OUTPUT = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid().ToString())
        $null = New-Item -ItemType File $env:GITHUB_OUTPUT
        $output = & $script:Check -Base $Base -Head $Head -DefaultBranch 'main' `
            -HeadRepository $HeadRepository -Repository '51Degrees/example' `
            -PublishesPackages:$PublishesPackages -RepoPath $Repo |
            Out-String
        $result = [pscustomobject]@{
            ExitCode = $LASTEXITCODE
            Output = $output
            GitHubOutput = @(Get-Content $env:GITHUB_OUTPUT)
        }
        Remove-Item $env:GITHUB_OUTPUT
        return $result
    }
}

AfterAll {
    Remove-Item env:GITHUB_OUTPUT -ErrorAction SilentlyContinue
}

Describe 'check-pull-request-into-default.ps1' {

    AfterEach {
        if ($script:Repo) {
            Remove-Item -Recurse -Force $script:Repo
            $script:Repo = $null
        }
    }

    It 'passes a branch that changes only examples' {
        $script:Repo = New-PullRequest @(
            'examples/pipeline/human_confidence/main.go'
            'examples/pipeline/human_confidence/page.html') $script:Packages
        $result = Invoke-Check 'fix/examples' $script:Repo -PublishesPackages
        $result.ExitCode | Should -Be 0
        $result.GitHubOutput | Should -Be @('release=false')
    }

    It 'passes a branch that changes only documentation, inside a package too' {
        $script:Repo = New-PullRequest @(
            'docs/guide.md', 'device-detection/README.md',
            'device-detection/docs/index.html') $script:Packages
        (Invoke-Check 'fix/docs' $script:Repo).ExitCode | Should -Be 0
    }

    It 'passes a branch that changes only tests, by default or by the package''s Ignore' {
        $script:Repo = New-PullRequest @(
            'device-detection/tests/data.txt', 'device-detection/engine_test.go',
            'Tests/Unit/a.cs') $script:Packages
        (Invoke-Check 'fix/tests' $script:Repo).ExitCode | Should -Be 0
    }

    It 'passes a branch that changes only CI and an unpublished package' {
        $script:Repo = New-PullRequest @(
            '.github/workflows/build.yml', 'ci/build-project.ps1',
            'tools/gen.go') $script:Packages
        (Invoke-Check 'fix/ci' $script:Repo).ExitCode | Should -Be 0
    }

    It 'fails a branch that changes a file of a package, and names it' {
        $script:Repo = New-PullRequest @(
            'examples/pipeline/human_confidence/main.go'
            'device-detection/engine.go') $script:Packages
        $result = Invoke-Check 'fix/engine' $script:Repo
        $result.ExitCode | Should -Be 1
        $result.Output | Should -Match '::error title=Only rc merges package changes into main::'
        $result.Output | Should -Match 'device-detection: device-detection/engine.go'
        $result.Output | Should -Not -Match 'human_confidence'
        $result.GitHubOutput | Should -BeNullOrEmpty
    }

    It 'fails a branch that changes a package''s ExtraPaths' {
        $json = @([ordered]@{
            Name = 'device-detection'; Path = 'device-detection'
            ExtraPaths = @('vendor/hash'); DependsOn = @(); Publish = $true
        }) | ConvertTo-Json -Depth 5 -AsArray
        $script:Repo = New-PullRequest @('vendor/hash/hash.c') $json
        (Invoke-Check 'fix/vendor' $script:Repo).ExitCode | Should -Be 1
    }

    It 'fails a branch that changes tests of a package with IgnoreDefaults false' {
        $json = @([ordered]@{
            Name = 'device-detection'; Path = 'device-detection'
            DependsOn = @(); Publish = $true; IgnoreDefaults = $false
        }) | ConvertTo-Json -Depth 5 -AsArray
        $script:Repo = New-PullRequest @('device-detection/tests/data.txt') $json
        (Invoke-Check 'fix/tests' $script:Repo).ExitCode | Should -Be 1
    }

    It 'lets the repository''s ci/release-plan-filter.ps1 drop a file' {
        $script:Repo = New-PullRequest @() $script:Packages
        Set-Content (Join-Path $script:Repo 'ci' 'release-plan-filter.ps1') @(
            'param([string]$RepoPath, $Package, [string]$From, [string[]]$Files)'
            '$Files | Where-Object { $_ -notlike ''*.gen.go'' }')
        Add-Commit $script:Repo @()
        Add-Commit $script:Repo @('device-detection/table.gen.go')
        (Invoke-Check 'fix/generated' $script:Repo).ExitCode | Should -Be 0
    }

    It 'counts by the default branch''s rules, not the pull request''s' {
        $script:Repo = New-PullRequest @() $script:Packages
        Set-Content (Join-Path $script:Repo 'ci' 'packages.json') '[]'
        Add-Commit $script:Repo @('device-detection/engine.go')
        (Invoke-Check 'fix/rules' $script:Repo).ExitCode | Should -Be 1
    }

    It 'takes a repository with no ci/packages.json as one package' {
        $script:Repo = New-PullRequest @('examples/a.py', 'docs/a.md')
        (Invoke-Check 'fix/examples' $script:Repo).ExitCode | Should -Be 0
        Add-Commit $script:Repo @('src/engine.py')
        $result = Invoke-Check 'fix/engine' $script:Repo
        $result.ExitCode | Should -Be 1
        $result.Output | Should -Match '51Degrees/example: src/engine.py'
    }

    It 'fails a pull request from a fork into main, whatever it changes' {
        $script:Repo = New-PullRequest @('examples/a.py') $script:Packages
        $result = Invoke-Check 'fix/examples' $script:Repo -HeadRepository 'someone/example'
        $result.ExitCode | Should -Be 1
        $result.Output | Should -Match '::error title=Only rc merges into main::'
        (Invoke-Check 'rc' $null -HeadRepository 'someone/example' -PublishesPackages).ExitCode |
            Should -Be 1
    }

    It 'sends rc into main on to the release check when packages are published' {
        $result = Invoke-Check 'rc' $null -PublishesPackages
        $result.ExitCode | Should -Be 0
        $result.GitHubOutput | Should -Be @('release=true')
        (Invoke-Check 'rc' $null).GitHubOutput | Should -Be @('release=false')
    }

    It 'passes a pull request into another branch without reading its files' {
        $result = Invoke-Check 'fix/engine' $null -Base 'rc' -HeadRepository 'someone/example'
        $result.ExitCode | Should -Be 0
        $result.GitHubOutput | Should -Be @('release=false')
    }
}
