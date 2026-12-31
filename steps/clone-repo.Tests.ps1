# Tests for steps/clone-repo.ps1, and for the workflows that pass it the
# commit their Configure job cloned.
#
# Each clone test makes real repositories in a temporary folder and points
# the step's GitHub address at that folder, so nothing reaches GitHub.

BeforeAll {
    $script:Step = Join-Path $PSScriptRoot 'clone-repo.ps1'
    $script:RepoRoot = Split-Path $PSScriptRoot -Parent

    # Runs git, returns what it printed, and stops the test when git fails.
    function Invoke-Git {
        $output = git @args
        if ($LASTEXITCODE -ne 0) { throw "git $args failed with $LASTEXITCODE" }
        return $output
    }

    # The file address of a folder, which starts with a drive letter on
    # Windows and with a slash elsewhere.
    function Get-Url ([string]$Folder) {
        $path = $Folder -replace '\\', '/'
        if (-not $path.StartsWith('/')) { $path = "/$path" }
        return "file://$path"
    }

    # Adds a commit to the branch checked out and returns its id.
    function Add-Commit ([string]$Folder, [string]$Name) {
        Set-Content -Path (Join-Path $Folder "$Name.txt") -Value $Name
        Invoke-Git -C $Folder add . | Out-Null
        Invoke-Git -C $Folder commit --quiet -m $Name | Out-Null
        return Invoke-Git -C $Folder rev-parse HEAD
    }

    # A repository of the organization the step clones from, with one commit
    # on rc. It gives any commit asked for by id, as GitHub does.
    function New-Repository ([string]$Name) {
        $folder = Join-Path $script:Org $Name
        Invoke-Git init --quiet --initial-branch rc $folder | Out-Null
        Invoke-Git -C $folder config uploadpack.allowAnySHA1InWant true | Out-Null
        Add-Commit $folder 'first' | Out-Null
        return $folder
    }

    # Records the library's commit as the submodule `lib` of the repository,
    # and returns the repository's new commit.
    function Set-Submodule ([string]$Folder, [string]$Library, [string]$Commit) {
        $path = Join-Path $Folder 'lib'
        if (-not (Test-Path $path)) {
            Invoke-Git -C $Folder submodule --quiet add (Get-Url $Library) lib | Out-Null
        }
        Invoke-Git -C $path checkout --quiet $Commit | Out-Null
        Invoke-Git -C $Folder add lib | Out-Null
        Invoke-Git -C $Folder commit --quiet -m "lib at $Commit" | Out-Null
        return Invoke-Git -C $Folder rev-parse HEAD
    }

    # Runs the step as a workflow does, into the working folder, and returns
    # what it printed.
    function Invoke-Step ([hashtable]$Arguments, [string]$Name = 'demo') {
        & $script:Step -RepoName $Name -OrgName org -Branch rc -DestinationDir $script:Work @Arguments |
            Out-String
    }

    # The commit and the branch of the clone, or of a folder in it.
    function Get-Head ([string]$Path = '', [string]$Name = 'demo') {
        return Invoke-Git -C (Join-Path $script:Work "$Name/$Path") rev-parse HEAD
    }
    function Get-Branch {
        return Invoke-Git -C (Join-Path $script:Work 'demo') branch --show-current
    }

    # The jobs of a workflow file, each as its text from its name's line.
    function Get-Jobs ([string]$Path) {
        $text = (Get-Content -Raw $Path) -replace '\r', ''
        $jobs = $text.Substring($text.IndexOf("`njobs:`n"))
        return @([regex]::Split($jobs, '(?m)^(?=  [A-Za-z][\w-]*:$)') | Select-Object -Skip 1)
    }

    # The steps of a job, each as its text from its `- name:` line.
    function Get-Steps ([string]$Job) {
        return @([regex]::Split($Job, '(?m)^(?=      - name:)') | Select-Object -Skip 1)
    }

    $script:CloneScripts = 'nightly-publish\.(prebuild|build|test|compare-performance|package)\.ps1'
    $script:Workflows = @(Get-ChildItem (Join-Path $script:RepoRoot '.github/workflows/*.yml') |
        Where-Object { (Get-Content -Raw $_.FullName) -match 'nightly-publish\.configure\.ps1' })
}

Describe 'clone-repo.ps1' {
    BeforeEach {
        $script:Root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N').Substring(0, 8))
        $script:Org = Join-Path $script:Root 'org'
        $script:Work = Join-Path $script:Root 'work'
        New-Item -ItemType Directory -Path $script:Org, $script:Work -Force | Out-Null

        # The step clones https://github.com/org/demo. Git reads that address
        # as the folder org/demo here, clones a submodule from a folder, and
        # writes commits with a name. All are set for these tests alone.
        $script:Environment = @{
            GIT_CONFIG_COUNT    = '2'
            GIT_CONFIG_KEY_0    = 'protocol.file.allow'
            GIT_CONFIG_VALUE_0  = 'always'
            GIT_CONFIG_KEY_1    = "url.$(Get-Url $script:Root)/.insteadOf"
            GIT_CONFIG_VALUE_1  = 'https://github.com/'
            GIT_AUTHOR_NAME     = 'Test'
            GIT_AUTHOR_EMAIL    = 'test@example.com'
            GIT_COMMITTER_NAME  = 'Test'
            GIT_COMMITTER_EMAIL = 'test@example.com'
        }
        $script:Saved = @{}
        foreach ($name in @($script:Environment.Keys) + '_51DEGREES_COMMIT') {
            $script:Saved[$name] = [Environment]::GetEnvironmentVariable($name)
        }
        foreach ($name in $script:Environment.Keys) {
            Set-Item -Path "Env:$name" -Value $script:Environment[$name]
        }
        # A test gives the commit only when it means to.
        Remove-Item -Path 'Env:_51DEGREES_COMMIT' -ErrorAction SilentlyContinue
    }

    AfterEach {
        # A name that was not set before is removed, so that no later test
        # sees it.
        foreach ($name in $script:Saved.Keys) {
            if ($null -eq $script:Saved[$name]) {
                Remove-Item -Path "Env:$name" -ErrorAction SilentlyContinue
            } else {
                Set-Item -Path "Env:$name" -Value $script:Saved[$name]
            }
        }
    }

    It 'clones the newest commit on the branch when no commit is given' {
        $repo = New-Repository demo
        Add-Commit $repo 'second' | Out-Null
        $newest = Add-Commit $repo 'third'

        Invoke-Step | Out-Null

        Get-Head | Should -Be $newest
        Get-Branch | Should -Be 'rc'
    }

    It 'checks out the commit given, with the branch still checked out' {
        $repo = New-Repository demo
        $built = Add-Commit $repo 'second'
        Add-Commit $repo 'third' | Out-Null

        $output = Invoke-Step @{ Commit = $built }

        Get-Head | Should -Be $built
        Get-Branch | Should -Be 'rc'
        $output | Should -Match "Checking out $built"
    }

    It 'leaves _51DEGREES_COMMIT alone, so another repository cloned in the same step takes its newest commit' {
        # A repository's own package script may clone a second repository in
        # the step the workflow gives the variable to.
        $repo = New-Repository demo
        $env:_51DEGREES_COMMIT = Add-Commit $repo 'second'
        $other = New-Repository other
        $newest = Add-Commit $other 'newest'

        Invoke-Step -Name other | Out-Null

        Get-Head -Name other | Should -Be $newest
    }

    It 'moves a submodule to the commit the given commit records' {
        $library = New-Repository lib
        $old = Invoke-Git -C $library rev-parse HEAD
        $new = Add-Commit $library 'second'
        $repo = New-Repository demo
        $built = Set-Submodule $repo $library $old
        Set-Submodule $repo $library $new | Out-Null

        Invoke-Step @{ Commit = $built } | Out-Null

        Get-Head | Should -Be $built
        Get-Head 'lib' | Should -Be $old
    }

    It 'removes a submodule that the given commit does not have' {
        $library = New-Repository lib
        $repo = New-Repository demo
        $built = Invoke-Git -C $repo rev-parse HEAD
        Set-Submodule $repo $library (Invoke-Git -C $library rev-parse HEAD) | Out-Null

        Invoke-Step @{ Commit = $built } | Out-Null

        Get-Head | Should -Be $built
        Join-Path $script:Work 'demo/lib' | Should -Not -Exist
        Invoke-Git -C (Join-Path $script:Work 'demo') status --porcelain | Should -BeNullOrEmpty
    }

    It 'stops when the value is not a commit' {
        New-Repository demo | Out-Null

        { Invoke-Step @{ Commit = 'not-a-commit' } } | Should -Throw "*'not-a-commit' isn't a commit*"
    }

    It 'stops when the branch does not hold the commit' {
        $repo = New-Repository demo
        Invoke-Git -C $repo switch --quiet --create other | Out-Null
        $elsewhere = Add-Commit $repo 'elsewhere'
        Invoke-Git -C $repo switch --quiet rc | Out-Null

        { Invoke-Step @{ Commit = $elsewhere } } | Should -Throw "*doesn't hold commit '$elsewhere'*"
    }
}

Describe 'the workflows that run nightly-publish.configure.ps1' {
    It 'are found' {
        $script:Workflows.Count | Should -BeGreaterThan 0
    }

    It 'record the commit the Configure job cloned' {
        Get-Content -Raw (Join-Path $script:RepoRoot 'nightly-publish.configure.ps1') |
            Should -Match 'commit=\$Commit \| Out-File \$GitHubOutput'
        foreach ($workflow in $script:Workflows) {
            Get-Content -Raw $workflow.FullName |
                Should -Match '(?m)^      commit: \$\{\{ steps\.configure\.outputs\.commit \}\}\r?$' -Because $workflow.Name
        }
    }

    It 'give that commit to every later step that clones the repository, in a job that needs Configure' {
        foreach ($workflow in $script:Workflows) {
            $found = 0
            foreach ($job in Get-Jobs $workflow.FullName) {
                $steps = @(Get-Steps $job | Where-Object { $_ -match $script:CloneScripts })
                if ($steps.Count -eq 0) { continue }
                $name = ($job -split "`n")[0].Trim()
                $job | Should -Match '(?m)^    needs:.*\bConfigure\b' -Because "$($workflow.Name): $name"
                foreach ($step in $steps) {
                    $found++
                    $step | Should -Match '(?m)^ +_51DEGREES_COMMIT: \$\{\{ needs\.Configure\.outputs\.commit \}\}$' `
                        -Because "$($workflow.Name): ${name}: $(($step -split "`n")[0].Trim())"
                }
            }
            $found | Should -BeGreaterThan 0 -Because $workflow.Name
        }
    }

    It 'have each nightly-publish script pass that commit for the repository it builds, and nothing else' {
        foreach ($script in 'prebuild', 'build', 'test', 'package', 'compare-performance') {
            $text = Get-Content -Raw (Join-Path $script:RepoRoot "nightly-publish.$script.ps1")
            $text | Should -Match '(?m)^\./steps/clone-repo\.ps1 -RepoName \$RepoName .*-Commit \$env:_51DEGREES_COMMIT\r?$' `
                -Because "nightly-publish.$script.ps1"
        }
        Get-Content -Raw $script:Step | Should -Not -Match '_51DEGREES_COMMIT'
    }
}
