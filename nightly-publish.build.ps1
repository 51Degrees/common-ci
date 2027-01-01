param (
    [Parameter(Mandatory)][string]$RepoName,
    [Parameter(Mandatory)][string]$OrgName,
    [Parameter(Mandatory)][hashtable]$Options,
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

Write-Host "::group::Check the pre-built package files arrived"
# Each platform's files are built once, in its own Pre Build job, and all of
# them must be here before a package that bundles every platform is built. On a
# run that publishes, a missing one stops the build rather than ship, or hold
# back, an incomplete package; on a run that publishes nothing it is a warning.
$AllOptions = Get-Content "$RepoName/ci/options.json" | ConvertFrom-Json
./steps/check-package-artifacts.ps1 -Options $AllOptions -ArtifactsPath package-files -Publish (-not $DryRun)
Write-Host "::endgroup::"

Write-Host "::group::Build Package"
./steps/run-script.ps1 ./$RepoName/ci/build-package.ps1 $Options
Write-Host "::endgroup::"
