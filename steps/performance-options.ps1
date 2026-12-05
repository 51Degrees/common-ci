param (
    # The ci/options.json entries a nightly builds.
    [Parameter(Mandatory)][AllowNull()][AllowEmptyCollection()][object[]]$Options,
    # All keeps every entry as it is. Only keeps the entries that run the
    # performance tests, for the nightly performance run. None keeps every
    # entry with RunPerformance off, for the nightly release candidate run,
    # which leaves the performance tests to the nightly performance run.
    [ValidateSet('All', 'Only', 'None')][string]$Performance = 'All'
)
$ErrorActionPreference = "Stop"

foreach ($entry in $Options) {
    if ($Performance -eq 'Only' -and -not $entry.RunPerformance) {
        continue
    }
    if ($Performance -eq 'None' -and $entry.RunPerformance) {
        $entry.RunPerformance = $false
    }
    $entry
}
