param (
    # The ci/options.json entries, to find the ones that build a package. Each
    # such entry's Pre Build job uploads a package_<Name> artifact.
    [Parameter(Mandatory)][AllowNull()][AllowEmptyCollection()][object[]]$Options,
    # Where the Build job downloaded the package_<Name> artifacts, each in its
    # own folder named after the artifact.
    [string]$ArtifactsPath = "package-files",
    # True on a run that publishes, where a missing artifact fails the build.
    # False on a run that publishes nothing, a dry run, a release candidate or a
    # performance run, where a missing artifact is only a warning. The Build
    # job passes -not its DryRun.
    [bool]$Publish
)
$ErrorActionPreference = "Stop"

# Every entry that builds a package has its platform's files built once, in its
# own Pre Build job, and uploaded as the package_<Name> artifact. The Build job
# downloads them all, and some packages bundle every platform's files into one
# package (51degrees-dotnet's NuGet packages, 51degrees-node's npm package). A
# Pre Build that produced nothing, or an artifact that did not arrive, leaves
# that entry's folder absent or empty. A package that enumerates platforms then
# fails to build, and one that copies what it finds would be built, and
# published, with a platform missing.
#
# A repository whose packages carry no per-platform files (51degrees-go and
# 51degrees-php are source, so their Pre Build builds nothing) uploads no such
# artifact, so none of its entries' folders are here. That is not a fault, and
# is told apart from a missing platform by there being no arrived folder at all:
# the check acts only when some of the entries arrived and others did not, which
# is a bundle with a platform missing.
$required = @($Options | Where-Object { $_.PackageRequirement })
$arrived = @()
$missing = @()
foreach ($entry in $required) {
    $folder = Join-Path $ArtifactsPath "package_$($entry.Name)"
    $hasFiles = (Test-Path -LiteralPath $folder) -and
        @(Get-ChildItem -LiteralPath $folder -Recurse -File -ErrorAction SilentlyContinue).Count -gt 0
    if ($hasFiles) { $arrived += $entry.Name } else { $missing += $entry.Name }
}

if ($arrived.Count -eq 0) {
    Write-Host ("No per-platform package files arrived, so this repository's " +
        "packages carry none. Nothing to check.")
    return
}
if ($missing.Count -eq 0) {
    Write-Host "Every package entry's pre-built files arrived."
    return
}

$names = $missing -join ', '
$message = "The pre-built package files for these entries did not arrive in " +
    "'$ArtifactsPath', so a package that bundles every platform would be " +
    "missing one: $names. Each entry builds a package, so check its Pre Build " +
    "job ran and produced files."
if ($Publish) {
    throw $message
}
Write-Host ("::warning title=Missing package files::$message This run " +
    "publishes nothing, so the build goes on.")
