param (
    [Parameter(Mandatory=$true)]
    [string]$RepoName,
    [Parameter(Mandatory=$true)]
    [string]$OrgName,
    [Parameter(Mandatory=$true)]
    [int]$PullRequestId,
    # The branch the nightly merges into. A pull request into any other branch
    # is refused, even for an id given by hand.
    [string]$Branch,
    [bool]$DryRun
)
$ErrorActionPreference = "Stop"
$PSNativeCommandUseErrorActionPreference = $true


if ($PullRequestId -eq 0) {
    Write-Output "Not running for a PR"
    exit
}

$Pr = gh pr view -R $OrgName/$RepoName $PullRequestId --json number,headRefName,baseRefName,title | ConvertFrom-Json
$PrTitle = "#$($Pr.number) $($Pr.headRefName)->$($Pr.baseRefName): $($Pr.title)"

# A person merges every pull request into main or into the repository's
# default branch, including one whose id was given by hand.
$Default = (gh api "repos/$OrgName/$RepoName" | ConvertFrom-Json).default_branch

if ($DryRun) {
    Write-Output "Dry run - not merging"
} elseif ($Branch -and $Pr.baseRefName -cne $Branch) {
    Write-Output "::error title=Not merged::PR $PrTitle merges into '$($Pr.baseRefName)', and the nightly merges only into '$Branch'"
    exit 1
} elseif (@('main', $Default) -ccontains $Pr.baseRefName) {
    Write-Output "::warning title=Not merged::PR $PrTitle merges into '$($Pr.baseRefName)', which needs a person to merge it"
} else {
    Write-Output "Merging PR $PrTitle"
    gh api /repos/$OrgName/$RepoName/pulls/$PullRequestId/merge -X PUT -f "commit_title=Merged Pull Request '$PrTitle'" -f "merge_method=squash"
}
