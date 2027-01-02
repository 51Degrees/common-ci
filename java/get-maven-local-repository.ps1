# Gives the path of Maven's local repository. Run it inside the repository,
# so that the repository's own Maven settings, such as retrying a download
# that fails, apply to the plugin it needs. Maven writes its errors to
# standard output, which this keeps, so a failure is reported with them.
$ErrorActionPreference = "Stop"
$PSNativeCommandUseErrorActionPreference = $false

$answer = @(mvn help:evaluate -Dexpression="settings.localRepository" -q -DforceStdout --non-recursive)
if ($LASTEXITCODE -ne 0) {
    throw "mvn help:evaluate failed with exit code ${LASTEXITCODE}: $($answer -join "`n")"
}
$path = $answer | Where-Object { $_ } | Select-Object -Last 1
if (-not $path -or -not (Test-Path -LiteralPath $path -PathType Container)) {
    throw "mvn help:evaluate gave '$($answer -join "`n")', which isn't a folder"
}
return $path
