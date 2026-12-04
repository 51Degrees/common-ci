# Dot-sourced by build-package.ps1. Copies the bundle the publishing plugin
# wrote into the package folder, leaving out the local repository files the
# Central Portal rejects, and reads the copy from start to end as a stream, the
# way the Portal reads it.
#
# The bundle is never opened in Update mode. Disposing an archive opened that
# way writes it again, which can leave it unreadable as a stream on any .NET.
# .NET 10, which PowerShell 7.6 runs on, drops the data descriptor of the last
# entry of every bundle, though the entry's flags still say one follows. The
# Portal then fails on that entry ("Unexpected record signature"), as it did
# for the 51degrees-java 4.6.2 publish, while .NET's ZipFile and unzip read
# the archive without complaint.

# Maven 3.10 writes local repository files into the staging directory and the
# publishing plugin bundles them. Each is matched together with its checksums,
# e.g. _remote.repositories.sha1.
$PublishingBundleLocalRepoFiles = 'maven-metadata-local.xml', '_remote.repositories'

# True when the bundle entry named is a local repository file.
function Test-LocalRepoFile([string]$FullName) {
    $parts = $FullName -split '[\\/]'
    $name = $parts[-1]
    return [bool]($parts -contains '.locks' -or
        $PublishingBundleLocalRepoFiles.Where({ $name -eq $_ -or $name.StartsWith("$_.") }))
}

# Copies the bundle at Source to Destination. When it holds no local repository
# files it is copied as it is. Otherwise a new archive is written without them.
function Copy-PublishingBundle([string]$Source, [string]$Destination) {
    # .NET resolves a relative path from the process's folder, not from the
    # PowerShell location, so both are made full first.
    $Source = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Source)
    $Destination = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Destination)
    $from = [IO.Compression.ZipFile]::OpenRead($Source)
    try {
        $remove = @($from.Entries | Where-Object { Test-LocalRepoFile $_.FullName })
        if ($remove.Count -gt 0) {
            Remove-Item -LiteralPath $Destination -ErrorAction SilentlyContinue
            $to = [IO.Compression.ZipFile]::Open($Destination, 'Create')
            try {
                foreach ($entry in $from.Entries) {
                    if (Test-LocalRepoFile $entry.FullName) {
                        Write-Host "Removing $($entry.FullName)"
                        continue
                    }
                    $copy = $to.CreateEntry($entry.FullName, 'Optimal')
                    $copy.LastWriteTime = $entry.LastWriteTime
                    $in = $entry.Open()
                    try {
                        $out = $copy.Open()
                        try {
                            $in.CopyTo($out)
                        } finally {
                            $out.Dispose()
                        }
                    } finally {
                        $in.Dispose()
                    }
                }
            } finally {
                $to.Dispose()
            }
        }
    } finally {
        $from.Dispose()
    }
    if ($remove.Count -eq 0) {
        Write-Host "No local repository files in the publishing bundle"
        Copy-Item -LiteralPath $Source -Destination $Destination -Force
    }
}

# Reads the bundle at Path from start to end as a stream with ReadBundle.java,
# and throws if it cannot be. The JDK's source launcher needs Java 11 or later
# first on the path. The exit code is checked here, rather than by the
# caller's native command preference, so the error says what failed.
function Test-PublishingBundle([string]$Path) {
    $PSNativeCommandUseErrorActionPreference = $false
    java (Join-Path $PSScriptRoot 'ReadBundle.java') $Path
    if ($LASTEXITCODE -ne 0) {
        throw "The publishing bundle '$Path' cannot be read as a stream, so the Central Portal would reject it"
    }
}
