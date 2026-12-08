param (
    [Parameter(Mandatory=$true)]
    [string]$LanguageVersion,
    [string[]]$Dependencies
)

Write-Output "Checking Python version"
$version = (-split (python --version))[1]
if (-not $version) {
    throw "Python in the environment did not report a version"
}
Write-Output "Environment has Python $version"

# A version ending in t, such as 3.14t, is the free-threaded build. It prints
# the same version as the standard build, so the t is checked on its own.
$freeThreaded = $LanguageVersion -cmatch '^(?<number>\d+\.\d+(\.\d+)?)t$'
if ($freeThreaded) {
    $LanguageVersion = $Matches.number
}

if (-not $version.StartsWith($LanguageVersion)) {
    throw "Wrong Python version in the environment"
}

if ($freeThreaded) {
    $gilDisabled = python -c "print(__import__('sysconfig').get_config_var('Py_GIL_DISABLED'))"
    Write-Output "Py_GIL_DISABLED is $gilDisabled"
    if ($gilDisabled -ne '1') {
        throw "Python in the environment is not the free-threaded build"
    }
}

Write-Output "Installing dependencies"
pip install --upgrade pip
pip install @Dependencies || $(throw "pip install failed")
