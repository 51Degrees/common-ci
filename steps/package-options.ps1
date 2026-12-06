param (
    # The ci/options.json entries a job builds or tests.
    [Parameter(Mandatory)][AllowNull()][AllowEmptyCollection()][object[]]$Options,
    # The package version, added to each entry kept.
    [Parameter(Mandatory)][string]$Version,
    # The runner image for the entry that builds nothing.
    [string]$BuildPlatform = "ubuntu-latest"
)
$ErrorActionPreference = "Stop"

# The entries that build packages, each with the version, as a JSON array on
# one line for a job matrix. With none, one entry that builds nothing, so the
# workflow's YAML is still valid.
$Required = @()
foreach ($entry in $Options) {
    if ($entry.PackageRequirement) {
        $entry | Add-Member -Name "Version" -Value $Version -MemberType NoteProperty -Force
        $Required += $entry
    }
}
if ($Required.Count -eq 0) {
    $Required += [ordered]@{
        "Name" = "No Prebuild"
        "PackageRequirement" = $False
        "Image" = $BuildPlatform
    }
}
($Required | ConvertTo-Json -AsArray) -replace "`r?`n", ""
