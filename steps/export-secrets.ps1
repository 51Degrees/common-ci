<#
.SYNOPSIS
    Exports the job's secrets and variables into the environment, each under
    its own name.

.DESCRIPTION
    Two kinds of name are exported, and nothing else.

    A name a customer uses, in the demos and the examples, starts with
    _51DEGREES_. Every secret and every variable with that prefix is exported
    to every job, so an organization secret or variable with a _51DEGREES_
    name reaches the tests and the examples with no change to this
    repository.

    A secret that only CI uses has no prefix, and its name says what it does.
    These names are listed in ci-secrets.psd1, by the jobs that take them, so
    that a job receives only what it uses. The names under Every go to every
    job. Those under Publish go only to a job that publishes, and those under
    Sign only to a job that signs, and each of the two lists its names by
    language, so a job takes only those of the repository's language. A job
    given no language takes every language's names, with a warning, so a
    repository whose ci/options.json names no language still publishes. The names under Data are never exported, because
    the steps that download the data files set _51DEGREES_LICENSE_KEY from
    them. Nor are the names under Cache, which only the steps that encrypt and
    decrypt the shared copy of the assets take.

    Nothing is renamed, filled from another name or defaulted.

    A name holds one thing. A name this step exports that is both a secret
    and a variable is an error, even in a class the job does not take, so the
    step fails naming it and exports nothing.

    The log carries the names alone.

.PARAMETER Secrets
    The job's secrets as JSON: ${{ toJSON(secrets) }}.

.PARAMETER Vars
    The job's variables as JSON: ${{ toJSON(vars) }}.

.PARAMETER Publish
    The job publishes, so it takes the names under Publish.

.PARAMETER Sign
    The job signs, so it takes the names under Sign.
.PARAMETER Language
    The language of the calling repository, as its ci/options.json names it,
    which chooses the names under Publish and Sign the job takes.

.PARAMETER CallerList
    The calling repository's own list of the CI secrets its build and test
    scripts read, its ci/ci-secrets.psd1 as steps/get-caller-ci-secrets.ps1
    saved it, with the names under Scripts. Only the jobs that run the
    caller's build and test scripts pass it. When the file is not there, the
    caller has no list and nothing more is exported. A listed name is a
    secret, in capitals, digits and underscores, that does not start
    _51DEGREES_ and that ci-secrets.psd1 does not list in any class. Any
    other listed name stops the step, as does a listed name the job does not
    have as a secret.
#>
param(
    [Parameter(Mandatory)][string]$Secrets,
    [Parameter(Mandatory)][string]$Vars,
    [switch]$Publish,
    [switch]$Sign,
    [string]$CallerList,
    [string]$Language
)
$ErrorActionPreference = "Stop"

$prefix = '_51DEGREES_'
$ci = Import-PowerShellDataFile -Path (Join-Path $PSScriptRoot 'ci-secrets.psd1')
# Every name a class lists, whatever the language.
$allPublish = @($ci.Publish.Values | ForEach-Object { $_ })
$allSign = @($ci.Sign.Values | ForEach-Object { $_ })
# The names a class gives this job: those of its language, every language's
# when it was given none, and none for a language the class does not list.
function Get-ForLanguage ([hashtable]$Class, [string[]]$All) {
    if (-not $Language) {
        return $All
    }
    return @($Class[$Language.ToLowerInvariant()] | Where-Object { $_ })
}
$publishNames = Get-ForLanguage $ci.Publish $allPublish
$signNames = Get-ForLanguage $ci.Sign $allSign
if (-not $Language -and ($Publish -or $Sign)) {
    Write-Host ("::warning title=No language::No language was given, so this job " +
        "takes every language's publishing and signing names. Name the language " +
        "in ci/options.json so it takes only its own.")
}
# The languages that publish and sign with none of these names. Any other
# language that no class lists is likely misspelt, and would take none.
$withoutNames = @('cxx', 'go', 'php', 'rust')
if ($Language -and ($Publish -or $Sign) -and
    $Language.ToLowerInvariant() -cnotin @($ci.Publish.Keys) + @($ci.Sign.Keys) + $withoutNames) {
    Write-Host ("::warning title=Unknown language::No publishing or signing names " +
        "are listed for the language '$Language', so this job takes none.")
}

# The names the calling repository lists for its own scripts.
$caller = @()
if ($CallerList -and (Test-Path -LiteralPath $CallerList -PathType Leaf)) {
    $caller = @((Import-PowerShellDataFile -LiteralPath $CallerList).Scripts | Where-Object { $_ })
    $own = @($ci.Every) + $allPublish + $allSign + @($ci.Data) + @($ci.Cache)
    $refused = @($caller | Where-Object {
        $_ -cnotmatch '^[A-Z][A-Z0-9_]*$' -or $_.StartsWith($prefix, [StringComparison]::Ordinal) -or $_ -cin $own
    })
    if ($refused.Count -gt 0) {
        throw "The repository's ci/ci-secrets.psd1 may list only secrets that its own scripts read, not: $($refused -join ', ')"
    }
}

# Whether this step knows a name at all.
function Test-Known ([string]$Name) {
    return $Name.StartsWith($prefix, [StringComparison]::Ordinal) -or
        $Name -cin $ci.Every -or $Name -cin $allPublish -or $Name -cin $allSign -or
        $Name -cin $caller
}

# Whether this job takes a name it knows.
function Test-Taken ([string]$Name) {
    if ($Name -cin $allPublish -or $Name -cin $allSign) {
        return ($Publish -and $Name -cin $publishNames) -or ($Sign -and $Name -cin $signNames)
    }
    return $true
}

function Get-Named ([string]$Json) {
    $all = $Json | ConvertFrom-Json -AsHashtable
    if ($null -eq $all) { $all = @{} }
    $named = @{}
    foreach ($name in $all.Keys) {
        if (Test-Known $name) { $named[$name] = $all[$name] }
    }
    return $named
}

$namedSecrets = Get-Named $Secrets
$namedVars = Get-Named $Vars

$both = @($namedVars.Keys | Where-Object { $namedSecrets.ContainsKey($_) } | Sort-Object)
if ($both.Count -gt 0) {
    throw "Both a secret and a variable, and a name holds one thing: $($both -join ', ')"
}

$missing = @($caller | Where-Object { [string]::IsNullOrEmpty([string]$namedSecrets[$_]) } | Sort-Object -Unique)
if ($missing.Count -gt 0) {
    throw "The repository's ci/ci-secrets.psd1 lists secrets this job does not have: $($missing -join ', ')"
}

function Export-Named ([hashtable]$Named) {
    $exported = [System.Collections.Generic.List[string]]::new()
    foreach ($name in @($Named.Keys | Sort-Object)) {
        if (-not (Test-Taken $name)) { continue }
        $value = [string]$Named[$name]
        if ([string]::IsNullOrEmpty($value)) { continue }

        # This process, for a script run in the same step.
        Set-Item -Path "Env:$name" -Value $value

        # The steps that follow. The delimited form carries a value of any
        # number of lines, such as a certificate or a key file.
        if (-not [string]::IsNullOrEmpty($env:GITHUB_ENV)) {
            $delimiter = "END_$([guid]::NewGuid().ToString('N'))"
            Add-Content -Path $env:GITHUB_ENV -Value "$name<<$delimiter", $value, $delimiter
        }

        $exported.Add($name)
    }
    return $exported
}

$exportedSecrets = Export-Named $namedSecrets
$exportedVars = Export-Named $namedVars

if ($exportedSecrets.Count -gt 0) {
    Write-Host "Exported $($exportedSecrets.Count) secret(s): $($exportedSecrets -join ', ')"
} else {
    Write-Host "No secret to export."
}
if ($exportedVars.Count -gt 0) {
    Write-Host "Exported $($exportedVars.Count) variable(s): $($exportedVars -join ', ')"
} else {
    Write-Host "No variable to export."
}
