# Design

This document lays out the overall design of continuous integration in this repository.

## Structure

### Workflows

Workflows are the overall scripts which achieve a goal of CI. For example, one workflow will
run all the tests required to merge a pull request, then complete the pull request.
Workflows mainly focus on the order of steps, and the actual work is done by individual steps.
Workflows are implemented in both PowerShell, and GitHub Actions.
A table of workflows can be found in [Readme](./README.md).

Workflows contained in this repository are reused by all 51Degrees repositories to avoid repetition. See [reusing workflows](https://docs.github.com/en/actions/using-workflows/reusing-workflows).

In addition to PowerShell scripts, the [EnricoMi/publish-unit-test-result-action/composite](https://github.com/EnricoMi/publish-unit-test-result-action)
action is used to display test results nicely in the run summary, and link as a check in related PRs.
The action requires Python, so it's wrapped in a [custom composite action](.github/actions/publish_test_results/action.yml)
which installs the supported version of Python before calling the action. This makes it independent
of the Python version that may have been installed on the runner in an earlier step.

### Steps

Steps are the scripts called by workflows. Almost exclusively implemented in PowerShell. The only
exception is setting up an environment, which is a set up step when running in GitHub Actions.
Details of the steps can be found in [Readme](./README.md)

Scripts should be written to support PowerShell 7.

### Scripts and Their Locations

| root scripts |
| ------------ |
| `nightly-data-file-change.ps1` |
| `nightly-package-update.ps1` |
| `nightly-pr-to-main.ps1` |
| `nightly-publish-main.ps1` |
| `nightly-submodule-update.ps1` |
| `nightly-documentation-update.ps1` |
| `monthly-copyright-update.ps1` |

| scripts in `.github/workflows` |
| ------------------------------ |
| `nightly-data-file-change.yml` |
| `nightly-package-update.yml` |
| `nightly-pr-to-main.yml` |
| `nightly-publish-main.yml` |
| `nightly-submodule-update.yml` |
| `nightly-documentation-update.yml` |
| `monthly-copyright-update.yml` |

*NOTE: The scripts above call the root PowerShell workflow scripts.*

| scripts in `steps` |
| ------------------ |
| `checkout-pr.ps1` |
| `clone-repo.ps1` |
| `commit-changes.ps1` |
| `compare-performance.ps1` |
| `configure-git.ps1` |
| `download-data-file.ps1` |
| `fetch-hash-assets.ps1` |
| `get-next-package-version.ps1` |
| `gunzip-file.ps1` |
| `has-changed.ps1` |
| `merge-pr.ps1` |
| `package-update-required.ps1` |
| `pull-request-to-main.ps1` |
| `push-changes.ps1` |
| `run-repo-script.ps1` |
| `update-sub-modules.ps1` |
| `update-tag.ps1` |

See [Steps Readme](./steps/README.md)

| scripts in `environments` |
| ------------------------- |
| `setup-msbuild.ps1` |

See [Environments Readme](./environments/README.md)

| scripts in `dotnet`, `java`, `node`, `php`, `python`, `go`, `c`, and `cxx` |
| -------------------------------------------------------------------------- |
| `build-project.ps1` |
| `get-next-package-version.ps1` |
| `build-package.ps1` |
| `package-dependency-update.ps1` |
| `publish-package.ps1` |
| `run-unit-tests.ps1` |
| `run-integration-tests.ps1` |
| `run-performance-tests.ps1` |

*NOTE: the scripts in the above table are less strict in their naming, and can vary slightly between languages. For example dotnet will have build-project-core.ps1 and build-project-framework.ps1*

See [CXX](./cxx/README.md). **TODO: Add others as they are completed**

| scripts in `[repository]/ci` |
| ---------------------------- |
| `build-project.ps1` |
| `build-package.ps1` |
| `build-package-requirements.ps1` |
| `fetch-assets.ps1` |
| `get-next-package-version.ps1` |
| `install-package.ps1` |
| `package-dependency-update.ps1` |
| `publish-package.ps1` |
| `run-integration-tests.ps1` |
| `run-performance-tests.ps1` |
| `run-unit-tests.ps1` |
| `setup-environment.ps1` |
| `options.json` |

*NOTE: these files in the table above MUST exist in the repository the workflow is run against, as they are called by the workflow. If a step is not relevant for a repository, then the file should do nothing and return a zero exit code.*

See [Repository Scripts](./REPO_SCRIPTS.md).

### Passing Variables

Input variables are passed to scripts in the standard way for PowerShell scripts.

Output variables are handled in one of two ways. Where possible, exit codes are used. Zero for
success, and non-zero otherwise. This should always be checked by the calling script, using
`$LASTEXITCODE`. Where more complex values are required, a variable name is passed as an input
parameter, and the parameter is set within the script using the `Set-Variable` function, using
`-Scope 1` so it is available to the caller (and only the caller).


### Names of secrets and variables

The `_51DEGREES_` prefix is only for the names a customer uses, in the demos and the examples. A secret that only CI uses has no prefix, and its name says what it does, such as `CI_ACCESS_TOKEN`, the token the jobs sign in to GitHub with, and `PUBLISH_ACCESS_TOKEN`, the token the publishing steps use. [steps/ci-secrets.psd1](steps/ci-secrets.psd1) lists the secrets that only CI uses, by the jobs that take them.

### Inversion of Control

By using the principals of inversion of control, many of the scripts can be generic, thus avoiding
duplication. The non generic part which must be provided to a workflow is the name of the repository
it is running on. This repository then defines exactly what it wants to do, using the common steps
as much as possible. This design means that there can be a single workflow, which can be run of many
repositories, and does not need to be specific about the language in it's design.

An example of a fully generic step is cloning a repository, or creating a pull request.
An example of a step which relies on inversion of control is building or testing a project.

Generally, the order of execution is:
1. Workflow is called with a repo name,
2. Workflow calls a script within the repo (e.g. build) with any configuration required,
3. The script within the repo then calls a generic script with the configuration required.

For example, for the pipeline-dotnet repository, the build step would look something
like:
1. Workflow calls `pipeline-dotnet/ci/build-project.ps1` with the build configuration e.g. `x64` and `Debug`,
2. That script then calls `dotnet/build-project.ps1` with the build configuration,
3. If the build succeeds, an exit code of 0 is returned, and this repeats all the way up.

```mermaid
sequenceDiagram
    participant WF as Workflow
    participant CI as Script within Common
    participant Script as Script within Repo
    participant GS as Generic Script

    WF->>WF: Read options.json from repo to object
    WF->>CI: Call with repo name, script name and options
    CI->>CI: Construct parameters list from options
    CI->>Script: Call with repo name and parameters from options
    Script->>GS: Call with required configuration
    GS-->>Script: Return exit code
    Script-->>CI: Return exit code
    CI-->>WF: Return exit code

```

### Build Options

Build options are configured in a common way across all repositories. Each repository has an options file in `ci/options.json` which is used by the workflows when calling build and test steps. Each element in an options item will be passed into the repo specific script as a parameter if the name matches and of the script parameters.

This contains a list of setups to build and test against. Each language may have different requirements for what is in each option, however the `Name` is required in all languages.

The common options available are listed below:

| Option | Mandatory | Type | Purpose |
| ------ | :-------: | ---- | ------- |
| `Name` | &check;   | string | Identifies the workflow jobs, and any artifacts which are created. |
| `RunPerformance` | | bool | If present and true, performance tests will be run and reported for this configuration. |
| `PackageRequirement` | | bool | If present and true, this will be used for the prebuild step in `nightly-publish-main` |

Workflows that build and test a repository will do so for each of the configurations listed in the options file.

An example of an options file is:

```json
[
    {
        "Name": "Debug_x64",
        "Configuration": "Debug",
        "Arch": "x64"
    },
    {
        "Name": "Debug_x86",
        "Configuration": "Debug",
        "Arch": "x86"
    }
]
```

Some languages which do not have an overarching solution file for multiple project in a repository may use these options to list the packages to build. For example, in node, a configuration could look like:
```json
{
    "Name": "project1",
    "Project": "./project1" // the path within the repo to one of the projects.
}
```

An example of a repo specific script consuming these options is:
```powershell
param (
    [string]$Name,
    [string]$Configuration,
    [string]$Arch
)
# Do some building with these options.
```
Note that the options object is not passed in "as is". It is parsed by `run-repo-script.ps1`, and the correct parameters populated.


### One shared copy of the assets

Some repositories need additional assets for running tests, being the data files and the test evidence, which
their `ci/fetch-assets.ps1` script asks for. The assets are downloaded from the Distributor and the
[data repository](https://github.com/51Degrees/data) once a day, into one copy, and every repository, branch, pull
request and run uses that copy. No other workflow, job or step downloads them, and nothing keeps a copy in a
repository's own Actions cache.

The one exception is the cloud service. Its builds download their own data files in CI and when they publish, so that
the service works with the latest files as soon as they are out each day. They call
[actions/fetch-assets](actions/fetch-assets/action.yml) with the data file license in `_51DEGREES_LICENSE_KEY` and its
`cache` and `lazy` inputs, and for them the action works exactly as it did before the shared copy. With `cache`, it
keeps `assets` in the cloud service's own Actions cache under a key of the day and the hash of the `assets` and
`cache` inputs, restores the day's entry, or with `lazy` only looks it up, and downloads with
`steps/fetch-assets.ps1 -Download` what the entry does not give, saving the entry when it was missing. Only the cloud
service's repository, which the action knows by its id, takes this path. In any other repository a step that has the
license fails and downloads nothing, because a license can reach a step without the step asking for it, as the export
step exports every `_51DEGREES_` name and an organization secret is named `_51DEGREES_LICENSE_KEY`. Every other
caller gives no license, and the action restores the shared copy.

The [Nightly Shared Assets](.github/workflows/nightly-shared-assets.yml) workflow is the only thing, apart from the
cloud service's builds, that downloads them. It runs at 00:05 UTC, before the first nightly of any repository, and can be started by hand. It downloads every
asset that [steps/shared-assets.psd1](steps/shared-assets.psd1) names, which is every asset that any repository's
`ci/fetch-assets.ps1` asks for, with the data file license. [steps/shared-assets.ps1](steps/shared-assets.ps1)
`-Save` then keeps the free files, those named in [steps/free-assets.psd1](steps/free-assets.psd1), as they are,
compresses every other file with gzip and encrypts it with `openssl enc -aes-256-cbc -pbkdf2` using the
`CACHE_ENCRYPTION_KEY` organization secret, and records the SHA-256 of every file as it is used in `sha256.json`. The
licensed files are compressed first because encrypted bytes do not compress, and the Enterprise IP Intelligence file
is about 7 GB as it is used and about 3 GB compressed. The workflow publishes the set as the `shared-assets` artifact
of its run, kept for two days.

The [prefetch_assets](.github/actions/prefetch_assets/action.yml) action restores the whole copy into `assets`, and
[actions/fetch-assets](actions/fetch-assets/action.yml), for a workflow outside this framework, restores the assets
it names. `prefetch_assets` takes the key as its `encryption-key` input. `actions/fetch-assets` takes it from
`CACHE_ENCRYPTION_KEY` in the calling step's environment, which a workflow sets on that step alone from the secret of
that name, as it sets `_51DEGREES_LICENSE_KEY` for a step that downloads. Both take the copy from the newest successful run of the workflow on a branch of common-ci, `main` unless
told otherwise, started by its schedule or by hand and less than 48 hours old, so the day before's copy serves until the day's is ready, as
[steps/find-shared-assets.ps1](steps/find-shared-assets.ps1) finds it. A run started any other way, such as by a pull
request, never counts. When there is no such copy and a run that would make one is queued or running, they wait for it,
looking every two minutes for up to 30 minutes. If the download fails, both try it once more. `prefetch_assets` restores only the assets named in its `assets` input
when it is given. They decrypt and decompress the licensed files and check every file against its SHA-256 with
`steps/shared-assets.ps1 -Restore`. The compressed bytes stream between gzip and openssl, so no compressed copy is
written to disk.

There is no fallback to the Distributor, because that would make a second copy. A missing copy, a copy more than 48
hours old, an asset the copy does not hold, or a file that does not restore to the bytes that were published fails the
step, naming the workflow to run. When the day's run fails, or when the workflow first reaches `main`, start it by
hand with `gh workflow run nightly-shared-assets.yml -R 51Degrees/common-ci`. An asset that a repository needs and
the copy does not hold is added to `steps/shared-assets.psd1`, and the workflow is started again.

The reusable workflows restore the copy in each job that builds or tests when the caller sets the `cache-assets`
input to `true`. They take it from the runs on the branch of common-ci the run uses, being `common-ci-ref`, or `main`
when that is empty, so a change to this workflow is tried on its own branch first. The repository's
`ci/fetch-assets.ps1` then finds its assets in the `${{ github.workspace }}/common/assets` directory. If a repository
requires assets to be located in a different place, [symbolic links](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.management/new-item?view=powershell-7.2#example-7-create-a-symbolic-link-to-a-file-or-folder)
or regular file copies may be used to put them in the right places during build.

In GitHub Actions, [steps/fetch-assets.ps1](steps/fetch-assets.ps1) never downloads an asset that is missing from
`assets`, and fails saying where the copy comes from. Only the Nightly Shared Assets workflow, and `actions/fetch-assets` for the cloud service, pass it `-Download`.
Outside GitHub Actions, as on a developer's machine, it downloads what is missing.

openssl reads the key from the environment, never from its command line. Only the step that encrypts the copy and the
steps that decrypt it take the key, and no step that runs a repository's own scripts has it.

## Entering Directories

Most steps are run from within a repository that has been cloned by the workflow. To ensure that
the correct working directory is always maintained, the following pattern is used:

```powershell
Push-Location $RepoPath

try {

    # Here is where we carry out the logic in the repository
    # directory.

}
finally {

    Pop-Location

}

exit $LASTEXITCODE
```

## Orchestration

Workflow PowerShell scripts should be in control of as much of the orchestration of steps as possible.
The basic format of this is along the lines of:

```pwsh
Write-Output "::group::Configure Git"
./steps/configure-git.ps1
Write-Output "::endgroup::"

if ($LASTEXITCODE -ne 0) {
    exit $LASTEXITCODE
}

Write-Output "::group::Clone $RepoName"
./steps/clone-repo.ps1 -RepoName $RepoName
Write-Output "::endgroup::"

if ($LASTEXITCODE -ne 0) {
    exit $LASTEXITCODE
}

## The rest of the steps...

exit 0
```

The YAML scripts then call these scripts, filling in the parameters from either constants or GitHub secrets:

```yml
steps:
  - name: Checkout Repository
    uses: actions/checkout@v2
    
  - name: Checkout reusable workflow dir
    uses: actions/checkout@v2
    with:
      repository: 51degrees/common-ci
      path: common
    
  - name: Some PowerShell Workflow
    shell: pwsh
    working-directory: ${{ github.workspace }}/common/
    env:
      CI_ACCESS_TOKEN: ${{ secrets.CI_ACCESS_TOKEN }}
    run: |
      . ${{ github.workspace }}/common/some-powershell-workflow.ps1 `
      -RepoName ${{ inputs.repo-name }}
```

There are cases where PowerShell workflows need to be broken up in order to use some logic specific to GitHub actions.
For example, testing on multiple platforms is carried out by separating jobs and passing variables:

```yml
jobs:
  Configure:
    runs-on: ubuntu-latest
    outputs:
      # Output from this job
      options: ${{ steps.get_options.outputs.options }}
    steps:
      # Common steps are omitted here for brevity
      - name: Get Build Options
        id: get_options
        shell: pwsh
        working-directory: ${{ github.workspace }}/common/
        run: |
          $OptionsFile = [IO.Path]::Combine($pwd, "${{ inputs.repo-name }}", "ci", "options.json")
          $Options = Get-Content $OptionsFile -Raw
          $Options = $Options -replace "`r`n", "" -replace "`n", ""
          # Output the options from options.json
          Write-Output options=$Options | Out-File -FilePath $Env:GITHUB_OUTPUT -Encoding utf8 -Append
          
  Test:
    needs: Configure
    strategy:
      matrix:
        # Input from the previous job
        options: ${{ fromJSON(needs.configure.outputs.options ) }}
    name: Test - ${{ matrix.options.name }}
    runs-on: ${{ matrix.options.image }}
    
    steps:
      # Common steps are omitted here for brevity
      - name: Some Test Workflow
        shell: pwsh
        working-directory: ${{ github.workspace }}/common/
        env:
          CI_ACCESS_TOKEN: ${{ secrets.CI_ACCESS_TOKEN }}
        run: |
          . ${{ github.workspace }}/common/some-powershell-workflow.ps1 `
          -RepoName ${{ inputs.repo-name }} `
          -Options $(ConvertFrom-Json -AsHashtable '${{ toJSON(matrix.options) }}')
```

## Logging

Logging should be carried out using `Write-Output`, unless it is a warning or an error, in which case `Write-Warning` and `Write-Error` are used respectively.

When calling steps from a workflow scripts, each script should be surrounded by the following format logs to separate them in GitHub actions output:
```sh
::group::Name of Step
## Output from step...
::endgroup::
```

## Dry Run

A `DryRun` parameter is passed to all the steps which could write changes to git or package managers. This includes `run-repo-script`, as a repo script could do this.
If the parameter is `true`, then any write operations should just be logged rather than executed. An example of this is:
```pwsh
$Command = "git push origin"
if ($DryRun -eq $False) {
  Invoke-Expression $Command
}
else {
  Write-Output "Dry run - not executing the following: $Command"
}
```

The parameter can be set when running from GitHub, and is passed to the scripts.

## Testing

## Integration Tests

The principal of integration tests is to test the package as a user would. I.e. the tests should not be run
from within a project, but instead be separate, and depend to the package built from the project.

To achieve this, the arrangement of integration tests is as follows:
1. Examples exist in a separate repository to the project they are demonstrating,
2. Examples reference packages using the relevant package manager e.g. NuGet, NPM, etc.,
3. Integration tests build the package, and deploy somewhere local (or a staging endpoint),
4. Integrations tests then clone the examples, update the references, and point to the staging source,
5. Examples are run as tests to confirm that the package works as intended.

## Performance Tests

Performance tests output their results in a common format. This is then picked
up by the workflow to compare with historic results.

### The results file is written by the example, not scraped from its output

The performance example or test writes the results JSON itself, and
`run-performance-tests.ps1` only copies that file into place through
[`steps/publish-performance-results.ps1`](/steps/publish-performance-results.ps1).
No adapter parses an example's console output.

This matters because a figure scraped from printed text is tied to the exact
wording and number formatting of that output. Renaming a label, changing a
number format or adding a unit is a cosmetic improvement that would silently
stop the graph updating, and that is easy to miss in review. Emitting the JSON
from the example makes the contract structured rather than textual.

For Device Detection and IP Intelligence, the results model and its JSON
serialisation live in a shared component within each repository, so the
examples in a repository emit an identical structure and there is one
definition of the schema to maintain.

### Schema

The results must contain a `HigherIsBetter` object, a `LowerIsBetter` object, or
both. Each maps metric names to numbers, where a higher or lower value means a
better metric respectively. The metric names are the series keys on the graph,
so they must stay stable across runs of the same configuration.

```json
{
    "HigherIsBetter": {
        "ResultsPerSecond": 100,
        "OtherResultsPerSecond": 200
    },
    "LowerIsBetter": {
        "SecondsPerResult": 0.001
    }
}
```

Any other members are allowed and are preserved in the published artifact. An
example that already writes a detailed per-configuration breakdown can keep it
alongside the two headline objects, which makes the detail available for
debugging without a second file to manage.

The results are written to `test-results/performance-summary/results_[name].json`
within the cloned repo, where `[name]` is the configuration name from
`options.json`. `publish-performance-results.ps1` validates the file and puts it
there:

```powershell
./steps/publish-performance-results.ps1 -SourceFile $RepoName/summary.json -Name $Name -RepoName $RepoName
```

It fails the run if the example produced no file, if the file is not valid JSON,
if it has neither headline object, or if any metric is not a number. Each of
those is a broken data point that is far cheaper to see here than in the plot.
A figure at or below zero only gets a warning here, because failing would fail
the `Test` job and stop that night's release. The comparison leaves it out.

Results are automatically picked up by the `nightly-pr-to-main` workflow, and written to artifacts. Past artifacts are then downloaded to find ones which match the same configuration name. Each metric is then plotted and written to the summary.

![Plot Example](./images/example-plot.png)

Runners differ in speed, and a slow one can give a figure a fraction of its usual size, so no fixed value is tested. A figure is outside its limits when it is below 75% of the lowest of the nine before it, or for a time, above the highest divided by 0.75. The configuration is then measured once more in the same run, on a new runner, and the better figure is compared and kept. The run fails only when both are outside the limits. An area on the plot shows the accepted range.

Every metric is a rate or a time, so a figure that is not a number above zero is
a broken measurement and not a result. `compare-performance.ps1` leaves it out of
the graph, the range and the check, and warns in the log. The y axis of the graph
stops at zero.

When the current figure is the broken one, the script takes it out of the results
file before anything else can fail, because the workflow uploads that file as
history however the step ends. The metric still gets a graph of its history, or
an empty graph if there is none, because the documentation embeds that file and
the images branch is recreated on every run. The step then fails, once the other
metrics are compared and the graphs are pushed. That does not stop a merge or a
release, because the `Compare Performance` step continues on error.

If the test passes, then the successful results are written to an artifact. Only successful results are used when getting past results. This prevents a performance degradation from changing the mean and deviation, which in turn could allow future degradations to pass this test.

Note that if there are less than ten data points, it is not considered a failure, but a warning is logged.

### What a failed comparison does

A failed comparison turns the nightly run red and does not stop a merge or a
release. Figures vary too much between GitHub runners for one night's result to
prove a regression, so the `Compare Performance` step continues on error, the
results are still kept as history, and a separate `ReportComparePerformance` job
then fails when that step failed.

The comparison fails when a metric with at least ten results is outside its
accepted range, when a results file can't be read, when the graphs can't be
published, or when a configuration that produced results on earlier runs produced
none. A configuration with `RunPerformance` set that has never produced results
gets a warning annotation on the run, because it has no graph to keep up to date.

## Job Scheduling

Github does not have a full-fledged job orchestrator, it only has some (limited) features that allow to trigger jobs after one another, f.e.:

- [workflow_run](https://docs.github.com/en/actions/using-workflows/events-that-trigger-workflows#workflow_run) triggers with activity type completed. limited by the fact that you can not chain more than 3 workflows
- [cross-repository](https://github.com/orgs/community/discussions/26323) triggers can be done via repository_dispatch

We need to seek a tradeoff between satisfying the requirements and stretching the github features. We propose to not use cross-repository dispatch triggers for now, but rather rely on proper timing of actions and workflow_run triggers within the repository. Let's start with terminal repositories (that are submodules for other repos).

### common-ci
* Nightly Shared Assets runs at 5 0 * * *, before the nightly of any repository, because every build restores the one copy of the assets it makes. See [One shared copy of the assets](#one-shared-copy-of-the-assets).

### 51degrees-cxx
51degrees-cxx holds what were common-cxx, device-detection-cxx, ip-intelligence-cxx and ip-graph-cxx.
* Nightly Pipeline should run at 35 0 * * *. It updates the submodules, merges the eligible pull requests and publishes, in that order, and can take up to 1.5 hours.
  Its pull requests target `rc` and it merges into `rc`, so what it publishes from `main` changes only when `rc` is released into `main`.
* Monthly Copyright Update should run at 0 0 1 * *.

Other repos should start submodule updates around 0 2 * * *, after 51degrees-cxx has likely finished running:

### device-detection-dotnet
* Nightly Data File Change should run at 0 0 * * *
* Nightly Package Update should run at 0 0 * * *
* Nightly Submodule Update should run at 0 2 * * * - to incorporate updates from 51degrees-cxx
* Monthly Copyright Update should run at 0 0 1 * *
* Nightly PRs to Main should run on workflow_run complete after Submodule Update
* Nightly Publish Main should run on wokflow_run complete after PRs to Main
* Nightly Documentation Update should run at 30 3 * * * - as it is a completely independent job dealing with github pages, but should run presumably after PRs to Main is complete
* Other repos should follow suite of device-detection-dotnet, mainly run Submodule Update at 2 o'clock, then triggered by its completion Nightly PRs to Main, then triggered by its completion Nightly Publish Main
