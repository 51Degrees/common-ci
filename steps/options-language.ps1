param (
    # The ci/options.json entries of the repository.
    [Parameter(Mandatory)][AllowNull()][AllowEmptyCollection()][object[]]$Options
)
$ErrorActionPreference = "Stop"

# The repository's language, which chooses the publishing and signing secrets
# its jobs take, in lower case, or nothing when no entry names one. It is
# written into the jobs' commands, so it must be a plain word, and the entries
# must agree, or the jobs of one language would take another's secrets.
$languages = @($Options | Where-Object { $_.Language } | ForEach-Object { "$($_.Language)".ToLowerInvariant() } | Select-Object -Unique)
if ($languages.Count -gt 1) {
    throw "The entries of ci/options.json name more than one language: $($languages -join ', ')"
}
if ($languages.Count -eq 1 -and $languages[0] -cnotmatch '\A[a-z]+\z') {
    throw "Language '$($languages[0])' in ci/options.json is not a plain word"
}
"$($languages | Select-Object -First 1)"
