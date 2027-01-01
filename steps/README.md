# Steps

## Introduction

Steps are individual parts of a workflow, written in a way that is agnostic when it comes to both Operating System, and CI platform.
They are written as PowerShell scripts, so can be called locally, or in CI.

This document does not seek to describe the exact parameters of each script. For that, see the scripts themselves.

Most scripts take the name of the repository as a parameter, and will change to the directory of the cloned repo before carrying out their tasks.

## Checkout PR
**Script: `checkout-pr.ps1`**

Takes a pull request id, and repo name, and checks out the commit being merged.

This also makes sure to update any submodules.

The repository must be clones before calling this.

## Clone Repo
**Script: `clone-repo.ps1`**

Clones the repo by name into the working directory. Optionally, a branch name can be provided.

`-Commit` checks out that commit instead of the newest one on the branch, and stops if the branch doesn't hold it. The `nightly-publish.*.ps1` scripts pass the commit their workflow's Configure job cloned, so every job of a run builds and tests the same commit.

All repos are assumed to be in the 51Degrees organization. For example the name `"common-ci"` would be cloned from the URL `https://github.com/51degrees/common-ci`.

## Commit Changes
**Script: `commit-changes.ps1`**

Stages all changes in the repository, and commits them with the message provided.

## Publish Performance Results
**Script: `publish-performance-results.ps1`**

Validates the results JSON a performance example or test emitted and copies it
to `[repo]/test-results/performance-summary/results_[name].json`, where
`compare-performance.ps1` reads it. Every language's `run-performance-tests.ps1`
uses this rather than parsing an example's console output. A figure at or below
zero only warns, because failing would stop that night's release.

For a more in depth description of this, see [Performance Tests](/DESIGN.md#performance-tests)

## Compare Performance
**Script: `compare-performance.ps1`**

Compares the performance test results with previous runs, and outputs a graph to the summary.

Exits with a non-zero code when a metric is outside its accepted range, when a
results file can't be read, when the graphs can't be published, or when a
configuration that produced results on earlier runs produced none. A configuration
that has never produced results gets a warning annotation and is skipped.

With `-FindOnly` it never fails for a figure. It writes the configurations to
measure again to the file given. `-AgainDir` is the folder with the second
measurement, and the better of the two figures is compared.

For a more in depth description of this, see [Performance Tests](/DESIGN.md#performance-tests)

## Configure Git
**Script: `configure-git.ps1`**

Configures the default Git behavior in the following ways:
- Sets the auth token to use for any Git operations, read from `CI_ACCESS_TOKEN`,
- Sets the user and email for any commits,
- Disables pulling of Git LFS files by default.

## Download Data File
**Script: `download-data-file.ps1`**

Downloads a data file of the given type and product from the 51Degrees Distributor service, with the data license key read from `_51DEGREES_LICENSE_KEY`, which the step that downloads sets from the source secret that carries the products, `LICENSE_KEY_V4TAC_IPIV4ENTERPRISE` in the shared workflows. Fails naming that variable when it is not set.

## Fetch Assets
**Script: `fetch-assets.ps1`**

Puts the named assets into `./assets`. In GitHub Actions it uses the assets the shared copy restored there and downloads nothing, failing for an asset that is missing, unless it is given `-Download`, which only the Nightly Shared Assets workflow passes, and `actions/fetch-assets` for the cloud service, the one exception to the shared copy. Elsewhere it downloads what is missing, the free files from the data repository and the licensed files from the Distributor with `_51DEGREES_LICENSE_KEY`.

## Shared Assets
**Scripts: `shared-assets.ps1`, `find-shared-assets.ps1`**

`shared-assets.ps1 -Save` moves `./assets` into the `shared-assets` folder that the Nightly Shared Assets workflow publishes, compressing and then encrypting every file that `free-assets.psd1` does not name with `CACHE_ENCRYPTION_KEY` and recording the SHA-256 of each file as it is used. `-Restore` takes a downloaded copy back into `./assets`, decrypting, decompressing and checking each file, and fails naming any file that does not restore. `find-shared-assets.ps1` gives the run whose artifact holds the newest copy less than a day old, and fails naming the workflow to run when there is none. `shared-assets.psd1` lists the assets in the copy.

## Fetch Hash Assets
**Script: `fetch-hash-assets.ps1`**

Uses the `download-data-file` script to download a 51Degrees Hash V4.1 data file, and extracts it.

## Generate Accessors
**Script: `generate-accessors.ps1`**

Generates the strongly types accessors from the 51Degrees data file.

This will also copy the generated classes to the directory specified.

## Get PRs
**Script: `get-pull-requests.ps1`**

Gets the open PRs into the branch given, and sets the ids of valid PRs as an array under a variable name provided.

A PR is considered valid if it was created by one of the following roles:
- `OWNER`
- `COLLABORATOR`
- `MEMBER`
or was approved by a member of the 51Degrees Github organisation.

If one or more reviewers have been assigned to the PR, then the PR will only
be included if all reviewers have approved.

## Get Target Branch
**Script: `get-target-branch.ps1`**

Writes the branch the nightly's own pull requests target and the nightly merges into. For the default branch of a repository with an `rc` branch this is `rc`, because such a repository takes every change to its default branch through `rc`. Any other branch, and any repository without `rc`, is written back unchanged.

It fails if GitHub cannot be asked, rather than answering the default branch.

## Get Next Package Version
**Script: `get-next-package-version.ps1`**

Runs GitVersion in the repo, and stores the result object under the variable name provided.

This will use the GitVersion config in the repo, or the path to a common config can be supplied.

It first runs `install-gitversion.ps1`, so the version used does not depend on what the runner already has.

## GUnzip File
**Script: `gunzip-file.ps1`**

Unzips a GZip file.

## Install GitVersion
**Script: `install-gitversion.ps1`**

Makes sure the one pinned GitVersion version is installed. It reads the version with `dotnet-gitversion /version`, and when it differs runs `dotnet tool update --global --allow-downgrade`, which installs the pinned version, moves an older one up, or moves a newer one down (the flag needs .NET SDK 8.0.200 or later). It fails if the version is still wrong afterward. The pinned version is the default of the `Version` parameter, which is the only place it is set. The nightly publish workflows, the `bump-version` action and `get-next-package-version.ps1` all run it, and `gitversion-pin.Tests.ps1` fails if any other install appears.

## Has Changed?
**Script: `has-changed.ps1`**

Checks if there are any changes in the repo. If there are then a non-zero exit code is returned, otherwise zero.

## Merge PR
**Script: `merge-pr.ps1`**

Completes the pull request with the id provided.

Given a branch, it refuses a pull request into any other branch, so the nightly never merges into the default branch of a repository that takes changes through `rc`. A dry run merges nothing either way.

## Package Update Required?
**Script: `package-update-required.ps1`**

Takes the prospective version for the repo, and decides whether to publish it.

It exits 0, an update, when the version is not yet tagged and something other
than documentation has changed since the last release tag. It exits 1 when the
version is already tagged, or when every file changed since the last release
tag is a Markdown file or sits under `.github`, which holds the workflows,
images and templates that no package includes, because that release would
publish the same packages again. The last release tag is the highest release
tag of any package on `HEAD` or before it, as
[Version Tags](#version-tags) describes.

## PR to Main
**Script: `pull-request-to-main.ps1`**

Creates a pull request to the main branch of the repository.

## Push Changes
**Script: `push-changes.ps1`**

Push any committed changes in the repo to the branch that is currently checked out.

## Release Plan
**Script: `release-plan.ps1`**

Dot-sourced, rather than run, by the scripts of a repository that gives each package its own version, which lists its packages in `ci/packages.json` (see [Packages](/REPO_SCRIPTS.md#packages)).

`Get-ReleasePlan` gives the packages a publish of `HEAD` releases, in the order to publish them, each with its version and the reason. A package is released when a file that counts under its folders changed since its last tag, `<package>/<version>`, and every package that depends on it is released with it, because its requirement moves. A change only to documentation, tests, examples or a LICENSE file does not count, whatever the case of its name, unless the package sets `IgnoreDefaults` to false, and nor does a file the package's `Ignore` globs match. A repository can leave out more with a `ci/release-plan-filter.ps1` (see [Release Plan Filter](/REPO_SCRIPTS.md#release-plan-filter)). Each version is the package's last tag plus one patch, and a package with no tag starts at its `FirstVersion`. A package already tagged at `HEAD` is left out, so a second publish of the same commit releases nothing, and a package marked as not published, such as the examples, never is.

`Get-PackageVersions` gives the version of every published package once `HEAD` is released, which is its version in the plan, or its last release when the plan leaves it out, for a build that sets each package's version and its requirements on the others. It returns an ordered dictionary, in the order of `ci/packages.json`, from each package's name to its `Name`, `Path`, `Version`, `Previous` (its last release), `Release` (whether the plan releases it) and `Reason`. A function with a `[hashtable]` parameter takes the dictionary as it is, and reads each version as `$versions[<name>].Version`. Its values are every published package, so they are not a plan for the `-Plan` of `check-version-bump.ps1` or `check-release-interval.ps1`, which take `Get-ReleasePlan`'s output, because the interval check would refuse a package released less than a week ago that the release leaves alone.

## Check Pull Request Into Default
**Script: `check-pull-request-into-default.ps1`**

Run by `.github/workflows/only-rc-into-main.yml` on every pull request. Into the default branch, a pull request from `rc` passes and, where the repository publishes packages, goes on to the [release interval](#release-interval) check. One from a fork fails. One from any other branch passes when none of its changed files counts towards a published package, by the rules of [Release Plan](#release-plan) as the default branch has them, and fails when one does. A repository with no `ci/packages.json` is taken as one package that is the whole repository. A pull request into any other branch passes.

## Run Repo Script
**Script: `run-script.ps1`**

Runs a named script from within the `ci` directory of the repo supplied by name.
Any options are passed to this script as a hashtable. They are then parsed, checked against the parameters
required by the repo script, and used when calling the repo script.

The `RepoName`, `OrgName`, and `DryRun` parameters will always be available to the repo script, and do not need to be added to the options object.

For a more detailed description of options usage, see [Options](/DESIGN.md#build-options).

## Select Options
**Script: `select-options.ps1`**

Chooses the entries of a repository's `options.json` that a pull request is built on, and sets them as JSON under the variable name provided. The Configure job of `nightly-pull-request.yml` calls it for a pull request when the repository has `ci/select-options.ps1`.

[Select Options](/REPO_SCRIPTS.md#select-options) describes what it gives that script and what the script returns.


## Export Secrets
**Script: `export-secrets.ps1`**

Exports the job's secrets and variables into the environment, each under its own name, for the steps that follow.

Takes the job's secrets as JSON (`${{ toJSON(secrets) }}`) and its variables as JSON (`${{ toJSON(vars) }}`) and exports every secret and every variable whose name starts with `_51DEGREES_`, and every secret and variable named in [ci-secrets.psd1](ci-secrets.psd1), the list of the names that only CI uses, to the process environment and, under GitHub Actions, to `$GITHUB_ENV`. Nothing else is exported, and nothing is renamed, filled from another name or defaulted. The names listed under `Publish` are exported only with `-Publish`, which the job that publishes passes, and the names listed under `Sign` only with `-Sign`, which the job that signs passes. The names listed under `Data` are never exported, because the steps that download the data files set `_51DEGREES_LICENSE_KEY` from them. A name holds one thing, so a name the step exports that is both a secret and a variable is an error, and the step fails naming it and exports nothing. The log carries the names alone, for variables as for secrets.

With `-CallerList`, the step also exports the secrets that the calling repository's own `ci/ci-secrets.psd1` lists under `Scripts`, which [get-caller-ci-secrets.ps1](get-caller-ci-secrets.ps1) saved. Only the jobs that run the calling repository's build and test scripts pass it. When the file is not there, nothing more is exported. A listed name is a secret, in capitals, digits and underscores, that does not start `_51DEGREES_` and that `ci-secrets.psd1` does not list in any class. Any other listed name, and a listed name that the job does not have as a secret, stops the step, naming it, before anything is exported.

## Get Caller CI Secrets
**Script: `get-caller-ci-secrets.ps1`**

Saves the calling repository's `ci/ci-secrets.psd1`, read through the GitHub API, for `export-secrets.ps1 -CallerList`. A pull request job reads it from the branch the pull request goes into, a release pull request job from rc, and a publish job from the branch it builds. Saves nothing, and removes any file already at the path, when the repository has no such file. gh reads the token from `GH_TOKEN`.

## Update Sub-Modules
**Script: `update-sub-modules.ps1`**

Moves each submodule of the repo to the latest commit of the branch it follows, and only forward.

A submodule moves when that latest commit holds the commit the repo records for it. When it does not, for example because the repo records the head of a release branch that the submodule's main branch has not taken yet, the submodule stays where it is and the step says so with a warning. Moving it would take it backwards and drop every commit between the two. The step fetches the submodule's history to check this, because the clone holds one commit of each submodule.

## Update Tag
**Script: `update-tag.ps1`**

Tags the repository with the version supplied, and pushes the tag to GitHub.

A GitHub release is then created from the tag, with a description generated from the pull requests linked to the tag. Every file in the `package` folder is attached in the same call, with a folder zipped first and `dummy.txt` left out. gh publishes the release only once the files are attached, which matters because SourceForge's copy of the releases does not see files added after a release is published ([GitHub Importer](https://sourceforge.net/p/forge/documentation/GitHub%20Importer/)).

## Version Tags
**Script: `version-tags.ps1`**

Dot-sourced by `release-plan.ps1`, `check-version-bump.ps1`, `check-release-interval.ps1` and `package-update-required.ps1`, so that all four take the same tags as releases. A release tag is a version, after a package's name and a `/` where the repository tags each package on its own, and after a `v` where it wants one, as Go does, such as `4.5.103`, `v4.5.29`, `pipeline/4.5.129` or `pipeline/v4.5.171`. Each number of the version has no leading zero, as [Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html) item 2 requires, and build metadata, as in `4.3.5+2`, may follow and is ignored, as item 10 requires. Two rules are ours rather than Semantic Versioning's. A fourth number, as in `4.4.3.0`, may follow and is ignored. A pre-release, such as `4.5.8-49` or `v4.5.0-alpha.1`, is never a release, so a version is judged against the last normal version. Item 9 only ranks a pre-release below its own normal version, and item 11 ranks `4.6.0-alpha.1` above `4.5.96`. No other tag is a release either. `Get-VersionTags` lists the release tags of a checkout with their versions, highest last, and `ConvertFrom-VersionTag` reads one tag.

## Version directives

`+semver: minor` and `+semver: major` in a commit message are **never** taken
automatically. A directive makes the next release a new minor or major version
of every package the repository publishes, and a published version number can
never be reclaimed: NuGet cannot delete, crates.io cannot unpublish, and PyPI
burns the number even when a release is deleted.

`steps/version-directive.ps1` refuses such a pull request unless someone other
than the author, with write access, has applied the label
`version bump approved`. `steps/get-pull-requests.ps1` calls it, so the nightly
will not merge one on its own.

This is enforced here rather than through branch protection, because an
automation with bypass walks straight through a required review. On
18 September 2026 one directive, in the body of one commit, took sixteen NuGet
packages, three npm packages, five PyPI projects and three crates to 4.6
overnight, merged and published with nobody reading it.

## Version bumps at publish

`steps/check-version-bump.ps1` refuses a publish whose version moves the major
or minor place, comparing it with the highest version the repository has
already tagged. `nightly-publish.yml` runs it in the Configure job, straight
after the version is worked out and before anything is built or pushed.

A repository that gives each package its own version, tagged
`<package>/<version>`, cannot be checked from the one version the publish
works out. It provides `ci/check-version-bump.ps1`, which the publish runs in
place of this script. That script must refuse the same moves, with the same
exit codes, for every package it is about to publish, usually by running this
script once for each with `-TagPrefix` or `-ReleasedVersion`. The publish never
skips the check: it runs the repository's script when the repository has one,
and this script otherwise.

With `-Plan`, this script and `check-release-interval.ps1` check every package
of a release plan in one call, each against its own tags, and refuse when any
package is refused. The plan is the packages about to be published, and not
every package, which the interval check would refuse when one was released
less than a week ago. This script's `-RegistryVersionScript` also compares
each package with the version its registry has released, and refuses a
package with no tag that its registry has not released. See
[Check Version Bump](/REPO_SCRIPTS.md#check-version-bump).

It is at the publish rather than the merge on purpose. A version can arrive by
a `+semver` directive, a tag pushed by hand, a version committed in a file, or
one typed into a dispatch. Gating any one of those leaves the others open. The
publish is where they all meet.

To release a bump deliberately, run the workflow with `allow-version-bump`
set. That is a decision with somebody's name on it rather than something a
commit message does quietly.

## Release interval

`steps/check-release-interval.ps1` refuses a release that comes less than
seven calendar days, counted in UTC, after the last one, as
[Releasing at most once a week](/CONTRIBUTING.md#releasing-at-most-once-a-week)
explains. `nightly-publish.yml` runs it on the newest version tag, and a
repository with its own `ci/check-release-interval.ps1` runs that for each
package about to be published. `.github/workflows/only-rc-into-main.yml` runs it, through
`steps/check-release-pull-request.ps1`, on a pull request from `rc` into the
default branch, counting from the last one merged. Each script's help says how
it dates the last release.
