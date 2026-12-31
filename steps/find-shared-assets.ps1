<#
.SYNOPSIS
    Prints the id of the run whose shared-assets artifact holds the newest
    shared copy of the assets.

.DESCRIPTION
    The Nightly Shared Assets workflow publishes the shared copy once a day.
    The run used is the newest successful run of that workflow in common-ci,
    on the given branch, started by its schedule or by hand, that started
    less than MaxAgeHours ago and whose artifact has not expired. A run
    started any other way, such as by a pull request, never counts, so the
    copy every repository uses is made only by common-ci's own code.

    When there is no such run but one is queued or running, the script waits
    for it, because the nightlies of the repositories start soon after the
    schedule. Otherwise it fails naming the workflow to run. It never
    downloads the assets itself, because that would be a second copy.

    It reads GitHub with the token in GH_TOKEN. GitHub answers a request with
    a server error (HTTP 5xx), or not at all, now and then. The next usually works,
    so such a request is made again, up to ApiAttempts times in all. Any
    other failure ends the script at once.

.PARAMETER Branch
    The branch of common-ci whose runs make the copy. Defaults to main.
#>
param (
    [string]$Branch = 'main',
    [string]$Repository = '51Degrees/common-ci',
    [int]$MaxAgeHours = 48,
    [int]$WaitMinutes = 30,
    [int]$PollSeconds = 120,
    [int]$ApiAttempts = 4,
    [int]$ApiRetrySeconds = 15
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

$Workflow = 'nightly-shared-assets.yml'
$Artifact = 'shared-assets'
$Events = @('schedule', 'workflow_dispatch')
$Pending = @('queued', 'in_progress', 'waiting', 'pending', 'requested')

# What gh writes when a request got no answer: the connection could not be made
# or was lost, or the name of the host was not found.
$NoAnswer = '(dial|read|write) tcp|i/o timeout|TLS handshake|connection re(set|fused)|no such host|\bEOF\b|deadline exceeded|error connecting to'

# The answer gh api gives for a path. A server error or a failed connection is
# asked again after a pause that grows with each attempt. gh writes the error to its error
# stream, which is read here rather than stopping the script. It is 'gh:
# Server Error (HTTP 502)' when GitHub answers in JSON, and 'gh: HTTP 502'
# when it does not.
function Invoke-GitHubApi ([string]$Path) {
    $PSNativeCommandUseErrorActionPreference = $false
    for ($attempt = 1; ; $attempt++) {
        $global:LASTEXITCODE = 0
        try {
            $output = @(gh api $Path 2>&1)
            $errors = @($output | Where-Object { $_ -is [Management.Automation.ErrorRecord] })
            if ($LASTEXITCODE -eq 0) {
                return ($output | Where-Object { $_ -isnot [Management.Automation.ErrorRecord] }) -join "`n"
            }
            $message = ($errors | ForEach-Object { "$_" }) -join ' '
            if (-not $message) {
                $message = "gh api $Path ended with exit code $LASTEXITCODE."
            }
        } catch {
            $message = $_.Exception.Message
        }
        if ($message -notmatch "\bHTTP 5\d\d\b|$NoAnswer" -or $attempt -ge $ApiAttempts) {
            throw $message
        }
        $what = $message -match $NoAnswer ? "The connection to GitHub failed for $Path" : "GitHub answered $Path with a server error"
        Write-Host "$what, so it is asked again ($attempt of $ApiAttempts): $message"
        Start-Sleep -Seconds ($ApiRetrySeconds * $attempt)
    }
}

# ConvertFrom-Json reads the times as UTC dates, and a test may give text.
function Get-Started ($Run) {
    $value = $Run.run_started_at ?? $Run.created_at
    if ($value -is [datetime]) {
        return [DateTimeOffset]$value.ToUniversalTime()
    }
    [DateTimeOffset]::Parse($value, [Globalization.CultureInfo]::InvariantCulture)
}

# The runs of the workflow on the branch that may hold a copy, newest first.
function Get-Runs {
    $query = "branch=$([uri]::EscapeDataString($Branch))&per_page=20&exclude_pull_requests=true"
    $runs = Invoke-GitHubApi "repos/$Repository/actions/workflows/$Workflow/runs?$query" | ConvertFrom-Json
    @($runs.workflow_runs | Where-Object {
        $_.event -cin $Events -and $_.head_repository.full_name -eq $Repository
    } | Sort-Object { Get-Started $_ } -Descending)
}

function Test-Recent ($Run) {
    ([DateTimeOffset]::UtcNow - (Get-Started $Run)).TotalHours -lt $MaxAgeHours
}

function Test-Artifact ($Run) {
    $artifacts = Invoke-GitHubApi "repos/$Repository/actions/runs/$($Run.id)/artifacts?name=$Artifact" | ConvertFrom-Json
    @($artifacts.artifacts | Where-Object { $_.name -ceq $Artifact -and -not $_.expired }).Count -gt 0
}

$deadline = [DateTimeOffset]::UtcNow.AddMinutes($WaitMinutes)
while ($true) {
    $runs = Get-Runs
    $ready = $runs | Where-Object {
        $_.status -eq 'completed' -and $_.conclusion -eq 'success' -and (Test-Recent $_) -and (Test-Artifact $_)
    } | Select-Object -First 1
    if ($ready) {
        Write-Host "The shared copy comes from run $($ready.id), which started at $((Get-Started $ready).ToString('u')): $($ready.html_url)"
        return [string]$ready.id
    }
    $making = @($runs | Where-Object { $_.status -cin $Pending })
    if ($making.Count -eq 0) {
        throw "There is no copy of the shared assets less than $MaxAgeHours hours old from common-ci's Nightly Shared Assets workflow on its $Branch branch, and no run of it is making one. A run never downloads a copy of its own. Run that workflow with 'gh workflow run $Workflow -R $Repository --ref $Branch', or from https://github.com/$Repository/actions/workflows/$Workflow, then run this again."
    }
    if ([DateTimeOffset]::UtcNow -ge $deadline) {
        throw "There is no copy of the shared assets less than $MaxAgeHours hours old, and run $($making[0].id) of common-ci's Nightly Shared Assets workflow, which makes one, is still $($making[0].status) after $WaitMinutes minutes: $($making[0].html_url). A run never downloads a copy of its own, so run this again once that run has finished."
    }
    Write-Host "Waiting for run $($making[0].id) of the Nightly Shared Assets workflow, which is $($making[0].status): $($making[0].html_url)"
    Start-Sleep -Seconds $PollSeconds
}
