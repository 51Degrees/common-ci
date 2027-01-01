# Tests for steps/find-shared-assets.ps1, which finds the run of the Nightly
# Shared Assets workflow whose artifact holds the newest shared copy.
# Run with: Invoke-Pester ./steps/find-shared-assets.Tests.ps1
#
# gh is a function here that answers from the runs and artifacts each test
# sets, so nothing is read from GitHub. It fails first with each failure a
# test sets, as gh does when GitHub answers with an error. One test runs the
# step in its own pwsh process with a stand-in program for gh on the PATH,
# because the real gh writes its error to its error stream and ends with exit
# code 1, which a function cannot do.

BeforeAll {
    $script:Step = Join-Path $PSScriptRoot 'find-shared-assets.ps1'

    # A run as the workflow runs API gives it, started the given number of
    # hours ago.
    function New-Run ([long]$Id, [double]$HoursAgo, [string]$Status = 'completed',
        [string]$Conclusion = 'success', [string]$Event = 'schedule',
        [string]$Repository = '51Degrees/common-ci') {
        $started = [DateTimeOffset]::UtcNow.AddHours(-$HoursAgo).ToString('yyyy-MM-ddTHH:mm:ssZ')
        [ordered]@{
            id = $Id; status = $Status; conclusion = $Conclusion; event = $Event
            run_started_at = $started; created_at = $started
            html_url = "https://github.com/$Repository/actions/runs/$Id"
            head_repository = @{ full_name = $Repository }
        }
    }

    # Global, because the step calls gh from its own script scope.
    $global:FindSharedAssetsTest = @{}

    # Each call for the runs takes the next list from Polls, and keeps the
    # last one once they run out.
    function gh {
        $test = $global:FindSharedAssetsTest
        $url = $args[1]
        $test.Urls += $url
        if ($test.Failures.Count -gt 0) {
            $failure, $rest = $test.Failures
            $test.Failures = @($rest | Where-Object { $_ })
            throw $failure
        }
        if ($url -match '/actions/runs/(\d+)/artifacts') {
            $artifacts = @($test.Artifacts[[int]$Matches[1]] | Where-Object { $_ })
            return (@{ artifacts = $artifacts } | ConvertTo-Json -Depth 5)
        }
        $runs = $test.Polls[[Math]::Min($test.Poll, $test.Polls.Count - 1)]
        $test.Poll++
        return (@{ workflow_runs = @($runs) } | ConvertTo-Json -Depth 5)
    }

    function Invoke-Step ([hashtable]$Parameters = @{}) {
        & $script:Step -PollSeconds 0 -ApiRetrySeconds 0 @Parameters 6>$null
    }
}

AfterAll {
    Remove-Variable -Name FindSharedAssetsTest -Scope Global -ErrorAction SilentlyContinue
}

Describe 'find-shared-assets.ps1' {

    BeforeEach {
        $script:Test = $global:FindSharedAssetsTest
        $script:Test.Urls = @()
        $script:Test.Poll = 0
        $script:Test.Polls = @()
        $script:Test.Artifacts = @{}
        $script:Test.Failures = @()
    }

    It 'gives the newest successful run with its artifact' {
        $script:Test.Polls = @(, @((New-Run 3 1), (New-Run 2 2)))
        $script:Test.Artifacts = @{ 3 = @{ name = 'shared-assets'; expired = $false } }
        Invoke-Step | Should -Be '3'
    }

    It 'reads the runs of the branch it is given, main by default' {
        $script:Test.Polls = @(, @(New-Run 3 1))
        $script:Test.Artifacts = @{ 3 = @{ name = 'shared-assets'; expired = $false } }
        Invoke-Step | Out-Null
        $script:Test.Urls[0] | Should -Match '^repos/51Degrees/common-ci/actions/workflows/nightly-shared-assets\.yml/runs\?branch=main&'
        $script:Test.Urls = @()
        Invoke-Step @{ Branch = 'build/test' } | Out-Null
        $script:Test.Urls[0] | Should -Match 'branch=build%2Ftest&'
    }

    It 'skips a run that failed, a run started another way, and one from another repository' {
        $script:Test.Polls = @(, @(
            (New-Run 6 0.5 -Conclusion failure)
            (New-Run 5 1 -Event pull_request)
            (New-Run 4 1 -Event push)
            (New-Run 3 1 -Repository 'someone/common-ci')
            (New-Run 2 2 -Event workflow_dispatch)
        ))
        $script:Test.Artifacts = @{}
        foreach ($id in 2..6) { $script:Test.Artifacts[$id] = @{ name = 'shared-assets'; expired = $false } }
        Invoke-Step | Should -Be '2'
    }

    It 'skips a run whose artifact has expired or is missing' {
        $script:Test.Polls = @(, @((New-Run 4 1), (New-Run 3 2), (New-Run 2 3)))
        $script:Test.Artifacts = @{
            4 = @{ name = 'shared-assets'; expired = $true }
            3 = @{ name = 'other'; expired = $false }
            2 = @{ name = 'shared-assets'; expired = $false }
        }
        Invoke-Step | Should -Be '2'
    }

    # The day before's copy serves until the day's is ready.
    It 'gives the day before''s copy while it is less than 48 hours old' {
        $script:Test.Polls = @(, @(New-Run 2 30))
        $script:Test.Artifacts = @{ 2 = @{ name = 'shared-assets'; expired = $false } }
        Invoke-Step | Should -Be '2'
    }

    It 'fails naming the workflow to run when the newest copy is two days old' {
        $script:Test.Polls = @(, @(New-Run 2 48.5))
        $script:Test.Artifacts = @{ 2 = @{ name = 'shared-assets'; expired = $false } }
        { Invoke-Step } | Should -Throw '*less than 48 hours old*gh workflow run nightly-shared-assets.yml -R 51Degrees/common-ci --ref main*'
    }

    It 'looks again every two minutes while it waits' {
        (Get-Content -Raw -LiteralPath $script:Step) | Should -Match '\[int\]\$PollSeconds = 120'
        (Get-Content -Raw -LiteralPath $script:Step) | Should -Match '\[int\]\$MaxAgeHours = 48'
    }

    It 'fails when there are no runs' {
        $script:Test.Polls = @(, @())
        { Invoke-Step } | Should -Throw '*no run of it is making one*'
    }

    It 'waits for a run that is making a copy, then gives it' {
        # The comma keeps each poll's list a list of its own.
        $script:Test.Polls = @(
            , @((New-Run 3 0.1 -Status queued -Conclusion ''), (New-Run 2 49))
            , @((New-Run 3 0.1 -Status in_progress -Conclusion ''), (New-Run 2 49))
            , @((New-Run 3 0.1), (New-Run 2 49))
        )
        $script:Test.Artifacts = @{
            3 = @{ name = 'shared-assets'; expired = $false }
            2 = @{ name = 'shared-assets'; expired = $false }
        }
        Invoke-Step | Should -Be '3'
        $script:Test.Poll | Should -Be 3
    }

    It 'fails naming the run when it is still making the copy after the wait' {
        $script:Test.Polls = @(, @((New-Run 3 0.1 -Status in_progress -Conclusion ''), (New-Run 2 49)))
        { Invoke-Step @{ WaitMinutes = 0 } } | Should -Throw '*run 3 *still in_progress after 0 minutes*'
    }
    It 'asks again when GitHub answers with a server error, and gives the run' {
        $script:Test.Polls = @(, @(New-Run 3 1))
        $script:Test.Artifacts = @{ 3 = @{ name = 'shared-assets'; expired = $false } }
        $script:Test.Failures = @('gh: Server Error (HTTP 502)', 'gh: HTTP 504')
        Invoke-Step | Should -Be '3'
        $script:Test.Urls.Count | Should -Be 4
    }

    It 'stops after ApiAttempts server errors, naming the error' {
        $script:Test.Polls = @(, @(New-Run 3 1))
        $script:Test.Failures = @(1..3 | ForEach-Object { 'gh: Server Error (HTTP 502)' })
        { Invoke-Step @{ ApiAttempts = 3 } } | Should -Throw -ExpectedMessage '*HTTP 502*'
        $script:Test.Urls.Count | Should -Be 3
    }

    It 'asks again when <_>, and gives the run' -ForEach @(
        'dial tcp 192.0.2.1:443: i/o timeout'
        'net/http: TLS handshake timeout'
        'read: connection reset by peer'
        'read tcp 192.0.2.2:50000->192.0.2.1:443: wsarecv: An existing connection was forcibly closed by the remote host.'
        'write tcp 192.0.2.2:50000->192.0.2.1:443: write: broken pipe'
        'EOF'
        'unexpected EOF'
        'dial tcp: lookup api.github.com: no such host'
        'error connecting to api.github.com'
    ) {
        $script:Test.Polls = @(, @(New-Run 3 1))
        $script:Test.Artifacts = @{ 3 = @{ name = 'shared-assets'; expired = $false } }
        $script:Test.Failures = @("Get `"https://api.github.com/runs?per_page=20`": $_")
        Invoke-Step | Should -Be '3'
        $script:Test.Urls.Count | Should -Be 3
    }

    It 'stops after ApiAttempts failed connections, naming the error' {
        $script:Test.Polls = @(, @(New-Run 3 1))
        $script:Test.Failures = @(1..3 | ForEach-Object { 'dial tcp 192.0.2.1:443: i/o timeout' })
        { Invoke-Step @{ ApiAttempts = 3 } } | Should -Throw -ExpectedMessage '*i/o timeout*'
        $script:Test.Urls.Count | Should -Be 3
    }

    It 'stops at once on an error that is not a server error' {
        $script:Test.Polls = @(, @(New-Run 3 1))
        $script:Test.Failures = @('gh: Not Found (HTTP 404)', 'gh: Not Found (HTTP 404)')
        { Invoke-Step } | Should -Throw -ExpectedMessage '*HTTP 404*'
        $script:Test.Urls.Count | Should -Be 1
    }

    # On Windows a stand-in for a program has to be a batch file, and cmd
    # splits the runs URL at its '&', so this runs on Linux and macOS only.
    It 'asks again when the gh program writes a server error and ends with exit code 1' -Skip:$IsWindows {
        # The stand-in fails its first call as gh does, then gives a run and
        # its artifact.
        $bin = Join-Path $TestDrive 'bin'
        New-Item -ItemType Directory $bin -Force | Out-Null
        $calls = Join-Path $bin 'calls.txt'
        $standIn = Join-Path $bin 'gh-stand-in.ps1'
        $run = (New-Run 3 1) | ConvertTo-Json -Depth 5 -Compress
        Set-Content $standIn @"
`$calls = '$calls'
Add-Content `$calls `$args[1]
if (@(Get-Content `$calls).Count -eq 1) {
    [Console]::Error.WriteLine('gh: Server Error (HTTP 502)')
    exit 1
}
if (`$args[1] -match '/artifacts') {
    '{"artifacts":[{"name":"shared-assets","expired":false}]}'
} else {
    '{"workflow_runs":[$run]}'
}
"@
        $pwsh = (Get-Process -Id $PID).Path
        $gh = Join-Path $bin 'gh'
        Set-Content $gh "#!/bin/sh`nexec `"$pwsh`" -NoProfile -File `"$standIn`" `"`$@`""
        chmod +x $gh
        $path = $env:PATH
        try {
            $env:PATH = $bin + [IO.Path]::PathSeparator + $path
            $output = & $pwsh -NoProfile -NonInteractive -File $script:Step -PollSeconds 0 -ApiRetrySeconds 0 2>&1 |
                ForEach-Object { "$_" }
            $code = $LASTEXITCODE
        } finally {
            $env:PATH = $path
        }
        $code | Should -Be 0 -Because ($output -join "`n")
        $output[-1] | Should -Be '3'
        ($output -join "`n") | Should -Match 'server error, so it is asked again \(1 of 4\): gh: Server Error \(HTTP 502\)'
        @(Get-Content $calls).Count | Should -Be 3
    }
}
