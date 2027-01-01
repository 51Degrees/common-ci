param (
    [Parameter(Mandatory)][string]$RepoName,
    [Parameter(Mandatory)][string]$OrgName,
    [Parameter(Mandatory)][Hashtable]$Options,
    [string]$Branch = "main",
    [string]$GitHubUser,
    [string]$GitHubEmail,
    [bool]$DryRun
)
$ErrorActionPreference = "Stop"

$Options += $PSBoundParameters # Add RepoName, DryRun etc.

Write-Host "::group::Configure Git"
./steps/configure-git.ps1 -GitHubUser $GitHubUser -GitHubEmail $GitHubEmail
Write-Host "::endgroup::"

Write-Host "::group::Clone $RepoName"
# The commit the Configure job cloned, which the workflow gives this step
# as _51DEGREES_COMMIT. Only this clone takes it: a repository script may
# clone another repository, which doesn't hold that commit.
./steps/clone-repo.ps1 -RepoName $RepoName -OrgName $OrgName -Branch $Branch -Commit $env:_51DEGREES_COMMIT
Write-Host "::endgroup::"


if ($Options.CI) {
    & "./$RepoName/$($Options.CI)/test.ps1" @Options
    exit $LASTEXITCODE
}

Write-Host "::group::Fetch Assets"
./steps/run-script.ps1 ./$RepoName/ci/fetch-assets.ps1 $Options
Write-Host "::endgroup::"

Write-Host "::group::Setup Environment"
./steps/run-script.ps1 ./$RepoName/ci/setup-environment.ps1 $Options
Write-Host "::endgroup::"

Write-Host "::group::Install Package From Artifact"
./steps/run-script.ps1 ./$RepoName/ci/install-package.ps1  $Options
Write-Host "::endgroup::"

Write-Host "::group::Run Integration Tests"
./steps/run-script.ps1 ./$RepoName/ci/run-integration-tests.ps1 $Options
Write-Host "::endgroup::"

if ($Options.RunPerformance) {
    Write-Host "::group::Run Performance Tests"
    ./steps/run-script.ps1 ./$RepoName/ci/run-performance-tests.ps1 $Options
    Write-Host "::endgroup::"
}
else {
    Write-Host "Skipping performance tests as they are not configured for '$($Options.Name)'"
}
