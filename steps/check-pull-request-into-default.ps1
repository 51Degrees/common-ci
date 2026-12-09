<#
.SYNOPSIS
Decides whether a pull request may merge into the repository's default branch,
and whether it is a release that the release interval check must see.

.DESCRIPTION
A pull request into any branch but the default one passes. Into the default
branch:

- one from another repository fails, as a fork's branch is not checked here
- one from the repository's own rc is a release when the repository publishes
  packages, and the release interval check decides it
- one from any other branch of the repository passes when none of its changed
  files counts towards a published package, and fails when one does

Only the code that ships in a published package waits for a release from rc.
Documentation, tests, examples, and CI reach the default branch when they are
ready. A changed file counts by the rules of release-plan.ps1: the package's
Path and ExtraPaths, its Ignore globs, the default set of ignored files unless
IgnoreDefaults is false, and the repository's ci/release-plan-filter.ps1 where
it has one.

The rules are those of the default branch, being ci/packages.json and
ci/release-plan-filter.ps1 at -From, so a pull request cannot change which of
its own files count. A repository with no ci/packages.json is taken as one
published package that is the whole repository, as any file in it but those
ignored by default may ship.

Writes release=true or release=false to GITHUB_OUTPUT when it is set.

.PARAMETER Base
The branch the pull request merges into.

.PARAMETER Head
The branch the pull request merges from.

.PARAMETER DefaultBranch
The repository's default branch.

.PARAMETER HeadRepository
The repository the pull request's branch is in, such as 51Degrees/51degrees-go.

.PARAMETER Repository
The repository the pull request merges into.

.PARAMETER PublishesPackages
Whether the repository publishes packages, so that a pull request from rc into
the default branch is a release.

.PARAMETER RepoPath
The checkout of the pull request's merge commit, needed for a pull request
from a branch other than rc into the default branch.

.PARAMETER From
The commit the pull request's changes are counted from, being the default
branch that the merge commit has as its first parent.
#>
param (
    [Parameter(Mandatory)][string]$Base,
    [Parameter(Mandatory)][string]$Head,
    [Parameter(Mandatory)][string]$DefaultBranch,
    [Parameter(Mandatory)][string]$HeadRepository,
    [Parameter(Mandatory)][string]$Repository,
    [switch]$PublishesPackages,
    [string]$RepoPath,
    [string]$From = 'HEAD^1'
)
$ErrorActionPreference = "Stop"
$PSNativeCommandUseErrorActionPreference = $true

. (Join-Path $PSScriptRoot 'release-plan.ps1')

function Set-Release([bool]$Release) {
    $value = $Release ? 'true' : 'false'
    if ($env:GITHUB_OUTPUT) {
        Add-Content -Path $env:GITHUB_OUTPUT -Value "release=$value"
    }
    Write-Output "A release of packages: $value."
}

# Puts the given file of the default branch in the checkout, or removes it
# when the default branch has none, so release-plan.ps1 reads the default
# branch's rules.
function Restore-FromBase([string]$File) {
    $PSNativeCommandUseErrorActionPreference = $false
    $null = git -C $RepoPath cat-file -e "${From}:$File" 2>$null
    $exists = $LASTEXITCODE -eq 0
    if ($exists -eq $true) {
        git -C $RepoPath checkout --quiet $From -- $File
    } else {
        Remove-Item (Join-Path $RepoPath $File) -Force -ErrorAction SilentlyContinue
    }
    return $exists
}

$pullRequest = "${HeadRepository}:$Head into $Base"

if ($Base -ne $DefaultBranch) {
    Write-Output "$pullRequest is allowed."
    Set-Release $false
    exit 0
}

if ($HeadRepository -ne $Repository) {
    Write-Output ("::error title=Only rc merges into $DefaultBranch::This pull " +
        "request merges ${HeadRepository}:$Head into $DefaultBranch. Open it " +
        "from a branch of $Repository instead.")
    exit 1
}

if ($Head -eq 'rc') {
    Write-Output "$pullRequest is allowed."
    Set-Release $PublishesPackages.IsPresent
    exit 0
}

if ([string]::IsNullOrEmpty($RepoPath) -eq $true) {
    throw "A pull request from $Head into $DefaultBranch needs -RepoPath, " +
        "the checkout of its merge commit."
}

$hasPackages = Restore-FromBase 'ci/packages.json'
$null = Restore-FromBase 'ci/release-plan-filter.ps1'
if ($hasPackages -eq $true) {
    $packages = @(Get-Packages $RepoPath | Where-Object { $_.Publish -eq $true })
} else {
    Write-Output ("$DefaultBranch has no ci/packages.json, so the whole " +
        "repository counts as one package.")
    $packages = @([pscustomobject]@{ Name = $Repository; Path = '.' })
}

$counted = @()
foreach ($package in $packages) {
    $files = @(Get-ChangedFiles $RepoPath $package $From)
    $counted += @(Select-CountedFiles $RepoPath $package $From $files |
        ForEach-Object { "$($package.Name): $_" })
}
# A filter may leave an exit code that was an answer, which must not read as
# a failure of this check.
$global:LASTEXITCODE = 0

if ($counted.Count -gt 0) {
    Write-Output ("::error title=Only rc merges package changes into " +
        "${DefaultBranch}::This pull request merges ${HeadRepository}:$Head " +
        "into $DefaultBranch and changes files that ship in a package. Open " +
        "it against rc instead, as only rc merges package changes into " +
        "$DefaultBranch.")
    Write-Output ""
    Write-Output "The files that count towards a package:"
    $counted | ForEach-Object { Write-Output "  $_" }
    exit 1
}

Write-Output ("$pullRequest is allowed, as none of its changed files counts " +
    "towards a package.")
Set-Release $false
