param (
    [Parameter(Mandatory)][string]$RepoName,
    [Parameter(Mandatory)][string]$OrgName,
    [string]$Branch = "main",
    [string]$ForceSwitchTo,
    # The commit to check out, which must be on $Branch. A workflow's
    # Configure job records the commit it cloned, and its later jobs pass it
    # here, so a commit pushed to the branch while the run goes on is never
    # built or tested in it. Empty takes the newest commit on $Branch.
    [string]$Commit,
    [string]$DestinationDir = "."
)
$ErrorActionPreference = "Stop"
$PSNativeCommandUseErrorActionPreference = $true

# Using short directory name to avoid/delay problems with long paths when cloning on Windows
$tmp = "$DestinationDir/b"

git clone --recurse-submodules --shallow-submodules --branch $Branch "https://github.com/$OrgName/$RepoName" $tmp

if ($Commit) {
    Write-Output "Checking out $Commit"
    try {
        git -C $tmp rev-parse --quiet --verify "$Commit^{commit}" | Out-Null
    } catch {
        throw "'$Commit' isn't a commit in $OrgName/$RepoName"
    }
    try {
        git -C $tmp merge-base --is-ancestor $Commit HEAD
    } catch {
        throw "Branch '$Branch' doesn't hold commit '$Commit'"
    }
    # The branch stays checked out, at the commit given, and each submodule
    # moves to the commit that one records. A submodule the newest commit
    # has and the given one doesn't is left as a folder git no longer
    # tracks, so it is removed.
    git -C $tmp reset --quiet --hard $Commit
    git -C $tmp clean --quiet -ffd
    git -C $tmp submodule update --init --recursive --depth 1
}

if ($ForceSwitchTo) {
    Write-Output "Switching to $ForceSwitchTo"
    git -C $tmp switch --recurse-submodules -C $ForceSwitchTo
}

git -C $tmp log -1

Write-Output "Renaming '$tmp' to '$RepoName'"
Rename-Item $tmp $RepoName
