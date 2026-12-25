param(
    [Parameter(Mandatory)][string]$RepoName,
    [string]$Name
)
$ErrorActionPreference = "Stop"
$PSNativeCommandUseErrorActionPreference = $true

$packagePath = "$PWD/package"

# Maven reads the repository's .mvn settings, such as its retries, only when it
# is given the repository. -N loads the root pom.xml alone, so the call does not
# need the parents and extensions of the modules. What it prints goes to the log
# too, because -q sends its errors to the output captured here.
mvn -N -f $RepoName help:evaluate -Dexpression="settings.localRepository" -q -DforceStdout |
    Tee-Object -Variable mvnLocalRepo | Out-Host

Write-Host "Entering '$RepoName'"
Push-Location $RepoName
try {
    Write-Host "Copying packages to the local repository"
    Copy-Item -Recurse "$packagePath/51degrees" "$mvnLocalRepo/com/51degrees"

    Write-Host "Local 51d maven repository contents:"
    Get-ChildItem "$mvnLocalRepo/com/51degrees"
} finally {
    Write-Host "Leaving '$RepoName'"
    Pop-Location
}
