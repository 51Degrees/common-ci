param (
    [Parameter(Mandatory=$true)]
    [string]$RepoName,
    [Parameter(Mandatory=$true)]
    [string]$OrgName,
    [string]$Branch = "main",
    [string]$GitHubUser,
    [string]$GitHubEmail,
    [Parameter(Mandatory=$true)]
    [string]$GitHubOutput,
    [bool]$DryRun,
    [string]$BuildPlatform = "ubuntu-latest",
    # Which entries run the performance tests, as steps/performance-options.ps1
    # says.
    [ValidateSet('All', 'Only', 'None')][string]$Performance = 'All'
)
$ErrorActionPreference = "Stop"

Write-Output "::group::Configure Git"
./steps/configure-git.ps1 -GitHubUser $GitHubUser -GitHubEmail $GitHubEmail
Write-Output "::endgroup::"

Write-Output "::group::Clone $RepoName"
./steps/clone-repo.ps1 -RepoName $RepoName -OrgName $OrgName -Branch $Branch
# The commit cloned, which the later jobs of the run check out in place of
# the newest commit on the branch.
$Commit = git -C $RepoName rev-parse HEAD
if (!($Commit -cmatch '^[0-9a-f]{40}$')) {
  Write-Error "The commit cloned, '$Commit', isn't a commit id"
  exit 1
}
Write-Output commit=$Commit | Out-File $GitHubOutput -Append
Write-Output "::endgroup::"

Write-Output "::group::Get Next Package Version"
./steps/run-script.ps1 ./$RepoName/ci/get-next-package-version.ps1 @{RepoName = $RepoName; VariableName = "Version"}
Write-Output version=$Version
if (!($Version -cmatch '^v?\d+\.\d+\.\d+(\.\d+)?(-[\w-]+(\.\d+)?)?$')) {
  Write-Error "Version '$Version' isn't valid"
  exit 1
}
Write-Output version=$Version | Out-File $GitHubOutput -Append
Write-Output "::endgroup::"

Write-Output "::group::Package Update Required"
# A repository that releases several packages, each with its own version and
# tagged '<package>/<version>', cannot answer this from one version: a plain
# tag lookup would find another package's tag of the same number. Such a
# repository decides for itself, in its own ci/package-update-required.ps1,
# with the same exit codes: 0 when something is to be released, 1 when not.
$global:LASTEXITCODE = 0
if (Test-Path ./$RepoName/ci/package-update-required.ps1) {
  & ./$RepoName/ci/package-update-required.ps1 -RepoName $RepoName -Version $Version
} else {
  ./steps/package-update-required.ps1 -RepoName $RepoName -Version $Version
}
Write-Output "update_required=$($LASTEXITCODE -eq 0 ? 'true' : 'false')" | Out-File $GitHubOutput -Append
Write-Output "::endgroup::"

Write-Output "::group::Get Options"
$AllOptions = Get-Content $RepoName/ci/options.json | ConvertFrom-Json
# The repository's language, which chooses the publishing and signing secrets
# its jobs take.
$Language = ./steps/options-language.ps1 -Options $AllOptions
Write-Output language=$Language | Out-File $GitHubOutput -Append
$Options = @(./steps/performance-options.ps1 -Options $AllOptions -Performance $Performance)
Write-Output $Options

$RequiredOptions = ./steps/package-options.ps1 -Options $Options -Version $Version -BuildPlatform $BuildPlatform
$RunPerformance = @($Options | Where-Object { $_.PackageRequirement -and $_.RunPerformance }).Count -gt 0
Write-Host $RequiredOptions
Write-Output options=$RequiredOptions | Out-File $GitHubOutput -Append

# The Build job packs every package the repository makes, and some pack the
# output of every entry (51degrees-dotnet's NuGet packages hold each
# platform's native library). So the Pre Build entries are every entry that
# builds a package, even where the tests run on fewer. With Only, the entries
# that don't run the performance tests already have RunPerformance off.
$PrebuildOptions = $Performance -eq 'Only' ? (./steps/package-options.ps1 -Options $AllOptions -Version $Version -BuildPlatform $BuildPlatform) : $RequiredOptions
Write-Host $PrebuildOptions
Write-Output prebuildoptions=$PrebuildOptions | Out-File $GitHubOutput -Append
if ($RunPerformance) { Write-Output runperformance=true | Out-File $GitHubOutput -Append }
Write-Output $RequiredOptions
Write-Output "::endgroup::"

exit # Ignore $LASTEXITCODE here
