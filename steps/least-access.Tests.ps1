# Checks that each job of the reusable workflows takes the secrets through one
# step alone. Run with: Invoke-Pester ./steps/least-access.Tests.ps1
#
# The secrets reach a job's scripts through steps/export-secrets.ps1, which
# exports them into the environment. A job receives only the secrets it uses,
# so the publishing names reach the job that publishes and the signing names
# the job that signs. These checks read each workflow job by
# job and look at where the secrets context appears.

# The files are listed at discovery, because each one becomes its own set of
# tests.
BeforeDiscovery {
    $root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $Workflows = @(Get-ChildItem (Join-Path $root '.github/workflows') -Filter '*.yml')
    $Actions = @(Get-ChildItem (Join-Path $root '.github/actions'), (Join-Path $root 'actions') -Recurse -Filter 'action.yml')
    $RestoringActions = @($Actions | Where-Object { (Get-Content -Raw $_.FullName) -cmatch 'shared-assets\.ps1" -Restore' })
}

BeforeAll {
    # The jobs of a workflow as name -> text. A job starts at a two-space
    # indented key under 'jobs:'.
    function Get-Jobs ([string]$Path) {
        $jobs = [ordered]@{}
        $name = $null
        $inJobs = $false
        foreach ($line in Get-Content -LiteralPath $Path) {
            if ($line -cmatch '^jobs:\s*$') { $inJobs = $true; continue }
            if (-not $inJobs) { continue }
            if ($line -cmatch '^  ([A-Za-z0-9_-]+):\s*$') {
                $name = $Matches[1]
                $jobs[$name] = ''
                continue
            }
            if ($name) { $jobs[$name] += "$line`n" }
        }
        # A job may run the steps of another, by a YAML anchor and its alias.
        foreach ($name in [string[]]$jobs.Keys) {
            if ($jobs[$name] -cnotmatch '(?m)^    steps: \*(\S+)$') { continue }
            $from = @($jobs.Values) -cmatch "(?m)^    steps: &$([regex]::Escape($Matches[1]))$"
            $jobs[$name] = $jobs[$name] -creplace '(?m)^    steps: \*\S+$', ("    steps:`n" + (Get-Steps $from[0] | Join-String))
        }
        return $jobs
    }

    # The steps of a job or an action as a list of texts. A step starts at a
    # '- ' at the indentation of the first item under 'steps:', which may have a YAML anchor,
    # and the list ends at the first line, other than a comment, indented less
    # than that.
    function Get-Steps ([string]$JobText) {
        $steps = @()
        $current = $null
        $inSteps = $false
        $indent = $null
        foreach ($line in $JobText -split "`n") {
            if (-not $inSteps) {
                if ($line -cmatch '^\s*steps:(\s*&\S+)?\s*$') { $inSteps = $true; $indent = $null }
                continue
            }
            if ($line -match '^\s*(#.*)?$') {
                if ($null -ne $current) { $current += "$line`n" }
                continue
            }
            $width = $line.Length - $line.TrimStart().Length
            if ($null -eq $indent) {
                if ($line -cnotmatch '^\s*- ') { $inSteps = $false; continue }
                $indent = $width
            }
            if ($width -lt $indent) {
                if ($null -ne $current) { $steps += $current }
                $current = $null
                $inSteps = $false
                continue
            }
            if ($width -eq $indent -and $line -cmatch '^\s*- ') {
                if ($null -ne $current) { $steps += $current }
                $current = ''
            }
            if ($null -ne $current) { $current += "$line`n" }
        }
        if ($null -ne $current) { $steps += $current }
        return $steps
    }

    # A step's text without its comment lines, so that a comment does not
    # decide what the step runs.
    function Get-Code ([string]$Step) {
        return (($Step -split "`n") | Where-Object { $_ -notmatch '^\s*#' }) -join "`n"
    }

    # The jobs that run a caller's build, test or publish scripts, and so need
    # the secrets in the environment.
    $script:ExportingJobs = @('PreBuild', 'Build', 'Test', 'TestAgain', 'Package', 'BuildAndTest', 'BuildAndTestAgain')

    # The data file license, which only the steps that download the data files
    # take.
    $script:Data = @((Import-PowerShellDataFile -Path (Join-Path $PSScriptRoot 'ci-secrets.psd1')).Data)

    # The key the shared copy's licensed files are encrypted with, which only
    # the steps that encrypt and decrypt them take.
    $script:Cache = @((Import-PowerShellDataFile -Path (Join-Path $PSScriptRoot 'ci-secrets.psd1')).Cache)
}

Describe 'Secrets in <_.Name>' -ForEach $Workflows {

    BeforeAll {
        $script:Jobs = Get-Jobs $_.FullName
    }

    It 'hands the secrets context only to the export step' {
        foreach ($name in $script:Jobs.Keys) {
            foreach ($step in Get-Steps $script:Jobs[$name]) {
                if ($step -cnotmatch 'toJSON\(secrets\)') { continue }
                ($step -cmatch 'export-secrets\.ps1') |
                    Should -BeTrue -Because "a step of $name takes the secrets context without exporting it"
            }
        }
    }

    It 'exports the secrets in each job that runs a caller''s scripts' {
        foreach ($name in $script:Jobs.Keys) {
            if ($name -cnotin $script:ExportingJobs) { continue }
            $script:Jobs[$name] | Should -Match 'export-secrets\.ps1' -Because "$name runs scripts that read the secrets"
        }
    }

    # The Build job builds the packages and signs them. The Package job
    # publishes them. Every other job takes neither class.
    It 'exports the signing names in the Build job alone and the publishing names in the Package job alone' {
        foreach ($name in $script:Jobs.Keys) {
            foreach ($step in Get-Steps $script:Jobs[$name]) {
                if ($step -cnotmatch 'export-secrets\.ps1') { continue }
                ($step -cmatch ' -Sign\b') | Should -Be ($name -ceq 'Build') -Because "only the Build job signs, and this is $name"
                ($step -cmatch ' -Publish\b') | Should -Be ($name -ceq 'Package') -Because "only the Package job publishes, and this is $name"
            }
        }
    }

    # The calling repository's own list goes to the jobs that run its build
    # and test scripts, and never to a job that publishes or signs.
    It 'passes the calling repository''s list only to the jobs that run its build and test scripts' {
        $callerJobs = @('BuildAndTest', 'BuildAndTestAgain', 'PreBuild', 'Test', 'TestAgain')
        foreach ($name in $script:Jobs.Keys) {
            foreach ($step in Get-Steps $script:Jobs[$name]) {
                if ($step -cnotmatch 'export-secrets\.ps1') { continue }
                ($step -cmatch ' -CallerList\b') | Should -Be ($name -cin $callerJobs) -Because "only the jobs that run the caller's build and test scripts take its list, and this is $name"
                if ($step -cmatch ' -CallerList\b') {
                    $step | Should -Not -Match ' -(Publish|Sign)\b' -Because 'a job that takes the list neither publishes nor signs'
                }
            }
        }
    }

    # The step that reads the list comes straight before the export step that
    # takes it. It reads at the branch the workflow was given, or the branch
    # the workflow runs on, and saves to the file the export step reads.
    It 'reads the calling repository''s list at the branch the workflow works on, straight before the step that takes it' {
        $refs = @(
            '${{ github.ref_name }}'
            '${{ inputs.branch != '''' && inputs.branch || github.ref_name }}'
        )
        foreach ($name in $script:Jobs.Keys) {
            $steps = @(Get-Steps $script:Jobs[$name])
            for ($i = 0; $i -lt $steps.Count; $i++) {
                if ($steps[$i] -cnotmatch 'export-secrets\.ps1' -or $steps[$i] -cnotmatch ' -CallerList\b') { continue }
                $steps[$i] | Should -Match ' -CallerList caller-ci-secrets\.psd1\b' -Because "the export step of $name reads the file the read step saves"
                $i | Should -BeGreaterThan 0 -Because "the export step of $name follows the step that reads the list"
                $read = $steps[$i - 1]
                $read | Should -Match 'get-caller-ci-secrets\.ps1' -Because "the step before the export step of $name reads the list"
                $read | Should -Match ' -Ref \$env:_51DEGREES_REF\b' -Because "the read step of $name takes the branch from _51DEGREES_REF"
                $read | Should -Match ' -Path caller-ci-secrets\.psd1\b' -Because "the read step of $name saves the file the export step reads"
                $ref = [regex]::Match($read, '(?m)^\s*_51DEGREES_REF:\s*(.+?)\s*$').Groups[1].Value
                $ref | Should -BeIn $refs -Because "the read step of $name reads at the branch the workflow works on"
                # Where the head of the pull request may choose rc instead,
                # the script decides from the event's own values.
                if ($_.Name -ceq 'nightly-pull-request.yml' -or $read -cmatch ' -HeadRef\b') {
                    $read | Should -Match ' -HeadRef \$env:_51DEGREES_HEAD_REF -HeadRepository \$env:_51DEGREES_HEAD_REPOSITORY\b'
                    $read | Should -Match '(?m)^\s*_51DEGREES_HEAD_REF: \$\{\{ inputs\.ci-secrets-branch \}\}\s*$'
                    $read | Should -Match '(?m)^\s*_51DEGREES_HEAD_REPOSITORY: \$\{\{ github\.event\.pull_request\.head\.repo\.full_name \}\}\s*$'
                }
            }
        }
    }

    # The automation token, CI_ACCESS_TOKEN, in a workflow that publishes
    # the publishing token, PUBLISH_ACCESS_TOKEN, the data file license, and
    # the key the shared copy is encrypted with.
    It 'reads by name only the automation token, the publishing token where it publishes, the data file license, and the cache key' {
        $text = Get-Content -Raw -LiteralPath $_.FullName
        $tokens = @('CI_ACCESS_TOKEN') + $script:Data + $script:Cache
        if ($_.Name -clike 'nightly-publish*.yml') { $tokens += 'PUBLISH_ACCESS_TOKEN' }
        foreach ($match in [regex]::Matches($text, '(?<![\w-])secrets\.([A-Za-z0-9_.-]+)')) {
            $match.Groups[1].Value | Should -BeIn $tokens -Because "$($match.Value) is not a token $($_.Name) reads by name"
        }
    }
}

Describe 'The data file license in <_.Name>' -ForEach $Workflows {

    BeforeAll {
        $script:Jobs = Get-Jobs $_.FullName
    }

    # The step of the Nightly Shared Assets workflow that downloads the data
    # files, and the step that runs the build and test script or the test
    # script, for the data file update example tests, set it as
    # _51DEGREES_LICENSE_KEY in their own env. No job takes it in its env, and
    # no export step takes it.
    It 'hands the data file license only to the steps that download the data files' {
        foreach ($name in $script:Jobs.Keys) {
            $inSteps = 0
            foreach ($step in Get-Steps $script:Jobs[$name]) {
                $count = 0
                foreach ($license in $script:Data) {
                    $count += [regex]::Matches($step, [regex]::Escape($license)).Count
                }
                if ($count -eq 0) { continue }
                $inSteps += $count
                $code = Get-Code $step
                $step | Should -Not -Match 'export-secrets\.ps1' -Because "an export step of $name takes no data file license"
                ($code -cmatch 'fetch-assets\.ps1 -Download\b' -or
                    $code -cmatch 'nightly-pull-request\.build-and-test\.ps1|nightly-publish\.test\.ps1') |
                    Should -BeTrue -Because "only the steps of $name that download the data files take the data file license"
                $step | Should -Not -Match 'GITHUB_ENV' -Because "a step of $name that takes the data file license keeps it to itself"
            }
            $inJob = 0
            foreach ($license in $script:Data) {
                $inJob += [regex]::Matches($script:Jobs[$name], [regex]::Escape($license)).Count
            }
            $inSteps | Should -Be $inJob -Because "$name takes the data file license in no env of its own"
        }
    }

    # The steps that download the data files and run the data file update
    # example tests each take it.
    It 'hands the data file license to each step that downloads the data files' {
        $names = ($script:Data | ForEach-Object { [regex]::Escape($_) }) -join '|'
        foreach ($name in $script:Jobs.Keys) {
            foreach ($step in Get-Steps $script:Jobs[$name]) {
                if ($step -cmatch 'fetch-assets\.ps1 -Download\b') {
                    $step | Should -Match "_51DEGREES_LICENSE_KEY: \$\{\{ secrets\.($names) \}\}" -Because "a step of $name downloads the data files"
                }
                if ($step -cmatch 'nightly-pull-request\.build-and-test\.ps1|nightly-publish\.test\.ps1') {
                    $step | Should -Match "_51DEGREES_LICENSE_KEY: \$\{\{ secrets\.($names) \}\}" -Because "a step of $name downloads the data files and runs the data file update example tests"
                }
            }
        }
    }

    # A workflow level env would hand it to every job, the publishing and
    # signing jobs among them.
    It 'names the data file license nowhere outside its jobs' {
        $text = Get-Content -Raw -LiteralPath $_.FullName
        $head = ($text -split '(?m)^jobs:\s*$', 2)[0]
        foreach ($license in $script:Data) {
            $head | Should -Not -Match ([regex]::Escape($license)) -Because "$($_.Name) names $license outside its jobs"
        }
    }
}

Describe 'The shared copy of the assets in <_.Name>' -ForEach $Workflows {

    BeforeAll {
        $script:Jobs = Get-Jobs $_.FullName
        $script:Text = Get-Content -Raw -LiteralPath $_.FullName
    }

    # The action that restores the copy takes it as its encryption-key input,
    # and the step that encrypts the copy sets it in its own env. No job takes
    # it in its env, and no export step takes it.
    It 'hands the encryption key only to the step that encrypts the copy and the action that restores it' {
        foreach ($name in $script:Jobs.Keys) {
            $inSteps = 0
            foreach ($step in Get-Steps $script:Jobs[$name]) {
                $count = 0
                foreach ($key in $script:Cache) {
                    $count += [regex]::Matches($step, "secrets\.$([regex]::Escape($key))\b").Count
                }
                if ($count -eq 0) { continue }
                $inSteps += $count
                if ($step -cmatch 'prefetch_assets') {
                    $step | Should -Match 'encryption-key: \$\{\{ secrets\.CACHE_ENCRYPTION_KEY \}\}'
                } else {
                    Get-Code $step | Should -Match 'shared-assets\.ps1 -Save' -Because "only the step of $name that encrypts the copy takes the key"
                    $step | Should -Match 'CACHE_ENCRYPTION_KEY: \$\{\{ secrets\.CACHE_ENCRYPTION_KEY \}\}'
                }
            }
            $inJob = 0
            foreach ($key in $script:Cache) {
                $inJob += [regex]::Matches($script:Jobs[$name], "secrets\.$([regex]::Escape($key))\b").Count
            }
            $inSteps | Should -Be $inJob -Because "$name takes the key in no env of its own"
        }
    }

    # Every repository uses the one copy, so nothing keeps assets in the
    # Actions cache of its own repository.
    It 'keeps no assets in the Actions cache' {
        foreach ($name in $script:Jobs.Keys) {
            foreach ($step in Get-Steps $script:Jobs[$name]) {
                if ($step -cnotmatch 'uses: actions/cache') { continue }
                $step | Should -Not -Match '(?m)^\s+path:.*asset' -Because "$name keeps assets in the Actions cache"
            }
        }
    }

    # Only that workflow passes -Download, so nothing else downloads in
    # GitHub Actions.
    It 'downloads the assets only in the Nightly Shared Assets workflow' {
        if ($_.Name -ceq 'nightly-shared-assets.yml') {
            $script:Text | Should -Match 'fetch-assets\.ps1 -Download\b'
        } else {
            $script:Text | Should -Not -Match 'fetch-assets\.ps1[^\r\n]*-Download\b'
        }
    }

    # The copy comes from the branch of common-ci whose scripts the run uses,
    # read with the automation token.
    It 'restores the copy made by the branch of common-ci the run uses' {
        foreach ($name in $script:Jobs.Keys) {
            foreach ($step in Get-Steps $script:Jobs[$name]) {
                if ($step -cnotmatch 'uses: \./\.github/actions/prefetch_assets') { continue }
                $step | Should -Match "common-ci-branch: \$\{\{ inputs\.common-ci-ref \|\| 'main' \}\}"
                $step | Should -Match 'github-token: \$\{\{ secrets\.CI_ACCESS_TOKEN \}\}'
                $step | Should -Match 'if: .*inputs\.cache-assets'
            }
        }
    }
}
Describe 'Secrets in the composite actions' {

    # The actions restore the shared copy and never run a caller's script, so
    # none takes the data file license as an input or sets it.
    It '<_.Directory.Name> runs no caller''s script and takes no data file license' -ForEach $Actions {
        $text = Get-Content -Raw -LiteralPath $_.FullName
        $text | Should -Not -Match 'ci/fetch-assets\.ps1'
        $text | Should -Not -Match 'license-key|_51DEGREES_LICENSE_KEY:'
    }

    # The cloud service is the one exception to the shared copy. Its builds
    # give the data file license, and actions/fetch-assets downloads for them,
    # and keeps its cache for them, in steps that run only then, while the
    # steps that restore the shared copy run only when it is not given. No
    # other action downloads or uses the Actions cache.
    It '<_.Directory.Name> downloads only for a caller that gives the data file license' -ForEach $Actions {
        $name = $_.Directory.Name
        $text = Get-Content -Raw -LiteralPath $_.FullName
        foreach ($step in Get-Steps $text) {
            $code = Get-Code $step
            if ($code -match '_51DEGREES_LICENSE_KEY') {
                $name | Should -Be 'fetch-assets'
                $step | Should -Match 'id: source'
            }
            $forCloud = $step -match "if: steps\.source\.outputs\.download == 'true'"
            if ($code -match 'fetch-assets\.ps1|actions/cache') {
                $name | Should -Be 'fetch-assets' -Because 'only fetch-assets downloads or uses the Actions cache, for the cloud service'
                $forCloud | Should -BeTrue -Because 'only a caller that gives the license downloads or uses the Actions cache'
            }
            if ($code -match 'fetch-assets\.ps1') {
                $step | Should -Match 'fetch-assets\.ps1" -Download -Assets \$names'
            }
            if ($name -eq 'fetch-assets' -and $code -notmatch 'id: source' -and -not $forCloud) {
                $step | Should -Match "if: steps\.source\.outputs\.download != 'true'" -Because 'a caller that downloads restores no shared copy'
            }
        }
    }

    It 'restores the shared copy in prefetch_assets and fetch-assets' -ForEach @{ Restoring = $RestoringActions } {
        @($Restoring | ForEach-Object { $_.Directory.Name } | Sort-Object) |
            Should -Be @('fetch-assets', 'prefetch_assets')
    }

    # actions/fetch-assets reads the key from the calling step's
    # environment, as a shared step reads its keys, so it neither takes it
    # as an input nor sets it.
    It 'reads the key for actions/fetch-assets from the calling step' -ForEach @{ Root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path } {
        $text = Get-Content -Raw -LiteralPath (Join-Path $Root 'actions/fetch-assets/action.yml')
        $text | Should -Not -Match 'encryption-key|CACHE_ENCRYPTION_KEY:'
        $text | Should -Match 'shared-assets\.ps1" -Restore -Names \$names'
    }

    # The key reaches the step that decrypts the copy and no other step of
    # the action.
    It '<_.Directory.Name> hands its encryption-key input only to the step that decrypts the copy' -ForEach $Actions {
        $text = Get-Content -Raw -LiteralPath $_.FullName
        foreach ($step in Get-Steps $text) {
            if ($step -cnotmatch 'inputs\.encryption-key') { continue }
            $step | Should -Match 'shared-assets\.ps1" -Restore' -Because 'only the step that decrypts the copy takes the key'
            $step | Should -Match 'CACHE_ENCRYPTION_KEY: \$\{\{ inputs\.encryption-key \}\}'
        }
    }

    It '<_.Directory.Name> takes no publishing or signing name' -ForEach $Actions {
        (Get-Content -Raw -LiteralPath $_.FullName) | Should -Not -Match ' -(Publish|Sign)\b'
    }
}
Describe 'How these checks read the steps' {

    # A job level env written after the steps belongs to no step, so the
    # checks above count it as the job's own.
    It 'ends the steps at a job key that follows them' {
        $job = @(
            '    runs-on: ubuntu-latest'
            '    steps:'
            '      - name: First'
            '        run: ./first.ps1'
            ''
            '      # A comment between the steps.'
            '      - name: Last'
            '        uses: ./.github/actions/example'
            '    env:'
            '      _51DEGREES_EXAMPLE: ${{ secrets.EXAMPLE }}'
        ) -join "`n"
        $steps = @(Get-Steps $job)
        $steps.Count | Should -Be 2
        $steps[0] | Should -Match 'first\.ps1'
        $steps[1] | Should -Match 'actions/example'
        $steps | Should -Not -Match '_51DEGREES_EXAMPLE'
    }

    It 'reads the steps of an action at whatever indentation they have' {
        $action = @(
            'runs:'
            '  using: "composite"'
            '  steps:'
            '    - name: First'
            '      shell: pwsh'
            '      run: ./first.ps1'
            '    - uses: ./example'
            '      with:'
            '        list:'
            '          - one'
        ) -join "`n"
        $steps = @(Get-Steps $action)
        $steps.Count | Should -Be 2
        $steps[1] | Should -Match '- one'
    }

    It 'reads the steps a job takes from another by a YAML alias' {
        $workflow = Join-Path $TestDrive 'alias.yml'
        @(
            'jobs:'
            '  First:'
            '    steps: &shared'
            '      - run: ./first.ps1'
            '      - run: ./last.ps1'
            '  Second:'
            '    env:'
            '      _51DEGREES_EXAMPLE: again'
            '    steps: *shared'
        ) | Set-Content $workflow
        $steps = @(Get-Steps (Get-Jobs $workflow)['Second'])
        $steps.Count | Should -Be 2
        $steps[1] | Should -Match 'last\.ps1'
    }

    It 'leaves the comments out of what a step runs' {
        $code = Get-Code "      - name: Build`n        # ./nightly-publish.test.ps1`n        run: ./build.ps1`n"
        $code | Should -Not -Match 'nightly-publish\.test\.ps1'
        $code | Should -Match 'build\.ps1'
    }
}

# The release pull request builds rc's scripts, so it reads rc's list of the
# CI secrets they read, not the list on the branch it goes into.
Describe 'The calling repository''s list in the release pull request' {
    BeforeAll {
        $script:Release = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot '../.github/workflows/release-pull-request.yml')
    }

    It 'runs only for the same repository''s rc' {
        $script:Release | Should -Match "github\.head_ref == 'rc'"
        $script:Release | Should -Match 'github\.event\.pull_request\.head\.repo\.full_name == github\.repository'
    }

    It 'reads the list from the branch the pull request comes from' {
        $script:Release | Should -Match '(?m)^\s*ci-secrets-branch: \$\{\{ github\.head_ref \}\}\s*$'
    }
}
