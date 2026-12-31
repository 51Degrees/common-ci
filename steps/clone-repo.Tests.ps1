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
    function Invoke-Step ([hashtable]$Arguments) {
        & $script:Step -RepoName demo -OrgName org -Branch rc -DestinationDir $script:Work @Arguments |
            Out-String
    }

    # The commit and the branch of the clone, or of a folder in it.
    function Get-Head ([string]$Path = '') {
        return Invoke-Git -C (Join-Path $script:Work "demo/$Path") rev-parse HEAD
    }
    function Get-Branch {
        return Invoke-Git -C (Join-Path $script:Work 'demo') branch --show-current
    }

    # The steps of a workflow file, each as its text from its `- name:` line.
    function Get-Steps ([string]$Path) {
        $text = Get-Content -Raw $Path
        return @([regex]::Split($text, '(?m)^(?=      - name:)') | Select-Object -Skip 1)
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

    It 'takes the commit from _51DEGREES_COMMIT, as the workflows set it' {
        $repo = New-Repository demo
        $built = Add-Commit $repo 'second'
        Add-Commit $repo 'third' | Out-Null
        $env:_51DEGREES_COMMIT = $built

        Invoke-Step | Out-Null

        Get-Head | Should -Be $built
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

    It 'give that commit to every later step that clones the repository' {
        foreach ($workflow in $script:Workflows) {
            $steps = @(Get-Steps $workflow.FullName | Where-Object { $_ -match $script:CloneScripts })
            $steps.Count | Should -BeGreaterThan 0 -Because $workflow.Name
            foreach ($step in $steps) {
                $step | Should -Match '_51DEGREES_COMMIT: \$\{\{ needs\.Configure\.outputs\.commit \}\}' `
                    -Because "$($workflow.Name): $(($step -split "`n")[0].Trim())"
            }
        }
    }
}
