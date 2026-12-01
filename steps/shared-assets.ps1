<#
.SYNOPSIS
    Moves the assets into the folder published as the shared copy, encrypting
    every file that is not free, or takes them back out of a downloaded copy
    and checks each one.

.DESCRIPTION
    The Nightly Shared Assets workflow downloads the assets into the assets
    folder and runs this with -Save, which moves them into the shared-assets
    folder that the workflow publishes as an artifact. A free file, one that
    free-assets.psd1 names, is moved as it is. Every other file is compressed
    with gzip, because encrypted bytes do not compress, then encrypted with
    openssl, AES-256-CBC with a key derived by PBKDF2 from
    CACHE_ENCRYPTION_KEY, and written as <name>.gz.enc. The SHA-256 of each
    file as it is used, and whether it is encrypted, go into sha256.json.
    Without CACHE_ENCRYPTION_KEY or openssl, or when openssl cannot encrypt a
    file, the step fails and leaves no shared-assets folder.

    The prefetch_assets action and actions/fetch-assets download the artifact
    into the shared-assets folder and run this with -Restore, which puts each
    file into the assets folder, decrypting and decompressing the encrypted
    ones, and checks it against its SHA-256. With -Names, only those assets
    are restored. An asset
    the copy lacks, a name outside the assets folder, a missing
    CACHE_ENCRYPTION_KEY or openssl, or a file that does not restore to the
    bytes that were saved fails the step, naming the files. Nothing is
    downloaded in their place. The shared-assets folder is removed either way.

    openssl reads the key from the environment, never from its command line,
    and nothing here prints it.

.PARAMETER Save
    Moves the assets into the shared-assets folder, before it is published.

.PARAMETER Restore
    Takes the assets out of the shared-assets folder, after it is downloaded.

.PARAMETER Names
    With -Restore, the assets to restore. Every asset in the copy when not
    given.

.PARAMETER Assets
    The assets folder. Defaults to assets.

.PARAMETER Shared
    The folder that is published and downloaded. Defaults to shared-assets.
#>
param(
    [Parameter(Mandatory, ParameterSetName = 'Save')][switch]$Save,
    [Parameter(Mandatory, ParameterSetName = 'Restore')][switch]$Restore,
    [Parameter(ParameterSetName = 'Restore')][string[]]$Names,
    [string]$Assets = 'assets',
    [string]$Shared = 'shared-assets'
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

$free = @((Import-PowerShellDataFile -Path (Join-Path $PSScriptRoot 'free-assets.psd1')).Keys)
$manifestName = 'sha256.json'
$cipher = @('-aes-256-cbc', '-pbkdf2', '-iter', '600000', '-md', 'sha256')
$hasKey = -not [string]::IsNullOrEmpty($env:CACHE_ENCRYPTION_KEY)
$hasOpenssl = [bool](Get-Command openssl -CommandType Application -ErrorAction SilentlyContinue)
$workflow = "common-ci's Nightly Shared Assets workflow (.github/workflows/nightly-shared-assets.yml)"

# The files under a folder, as paths relative to it with forward slashes.
function Get-RelativeFile ([string]$Folder) {
    $root = (Resolve-Path -LiteralPath $Folder).Path
    Get-ChildItem -LiteralPath $root -Recurse -File -Force | ForEach-Object {
        [IO.Path]::GetRelativePath($root, $_.FullName) -replace '\\', '/'
    }
}

# Runs openssl enc with the key from the environment, which the process
# inherits, and the data streamed through gzip on the way in or out, so no
# compressed copy is written to disk. -Pump gets openssl and copies the data
# into its input with -Feed, or out of its output with -Drain. openssl's own
# messages are dropped, and the caller names the file that failed.
$CopyBufferBytes = 1MB
function Invoke-Enc ([string[]]$Arguments, [switch]$Feed, [switch]$Drain, [scriptblock]$Pump) {
    $start = [Diagnostics.ProcessStartInfo]::new((Get-Command openssl -CommandType Application | Select-Object -First 1).Source)
    foreach ($argument in @('enc') + $Arguments + @('-pass', 'env:CACHE_ENCRYPTION_KEY')) {
        $start.ArgumentList.Add($argument)
    }
    $start.UseShellExecute = $false
    $start.WorkingDirectory = $PWD.ProviderPath
    $start.RedirectStandardInput = [bool]$Feed
    $start.RedirectStandardOutput = [bool]$Drain
    $start.RedirectStandardError = $true
    $process = [Diagnostics.Process]::Start($start)
    $errors = $process.StandardError.ReadToEndAsync()
    $pumped = $true
    try {
        & $Pump $process
    } catch {
        # openssl stopped reading, or wrote what is not gzip. It is stopped,
        # as it could otherwise wait for ever on a pipe no one reads.
        $pumped = $false
        try { $process.Kill() } catch { }
    } finally {
        if ($Feed) { try { $process.StandardInput.Close() } catch { } }
    }
    $process.WaitForExit()
    $null = $errors.Result
    return $pumped -and $process.ExitCode -eq 0
}

# The full path of a path relative to the current location, as .NET and
# openssl need, because neither knows PowerShell's location.
function Get-FullPath ([string]$Path) {
    $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
}

# Compresses Source with gzip into openssl, which encrypts it into Target.
function Protect-File ([string]$Source, [string]$Target) {
    $Source = Get-FullPath $Source
    $Target = Get-FullPath $Target
    Invoke-Enc (@('-e') + $cipher + @('-salt', '-out', $Target)) -Feed -Pump {
        param($process)
        $from = [IO.File]::OpenRead($Source)
        try {
            $zip = [IO.Compression.GZipStream]::new($process.StandardInput.BaseStream,
                [IO.Compression.CompressionLevel]::Optimal)
            try { $from.CopyTo($zip, $CopyBufferBytes) } finally { $zip.Dispose() }
        } finally {
            $from.Dispose()
        }
    }
}

# Decrypts Source with openssl and decompresses what it gives into Target.
function Unprotect-File ([string]$Source, [string]$Target) {
    $Source = Get-FullPath $Source
    $Target = Get-FullPath $Target
    Invoke-Enc (@('-d') + $cipher + @('-in', $Source)) -Drain -Pump {
        param($process)
        $to = [IO.File]::Create($Target)
        try {
            $zip = [IO.Compression.GZipStream]::new($process.StandardOutput.BaseStream,
                [IO.Compression.CompressionMode]::Decompress)
            try { $zip.CopyTo($to, $CopyBufferBytes) } finally { $zip.Dispose() }
        } finally {
            $to.Dispose()
        }
    }
}

function Get-Sha256 ([string]$Path) {
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

if ($Save) {
    if (Test-Path -LiteralPath $Shared) {
        Remove-Item -LiteralPath $Shared -Recurse -Force
    }
    if (-not (Test-Path -LiteralPath $Assets -PathType Container)) {
        throw "There is no $Assets folder, so there is nothing to put in the shared copy."
    }
    $files = @(Get-RelativeFile $Assets)
    if ($files.Count -eq 0) {
        throw "The $Assets folder is empty, so there is nothing to put in the shared copy."
    }
    $encrypted = @($files | Where-Object { $_ -cnotin $free })
    if ($encrypted.Count -gt 0 -and -not $hasKey) {
        throw "CACHE_ENCRYPTION_KEY is not set, so the shared copy is not made. These files go into it only encrypted: $($encrypted -join ', ')"
    }
    if ($encrypted.Count -gt 0 -and -not $hasOpenssl) {
        throw "openssl is not on the PATH, so the shared copy is not made. These files go into it only encrypted: $($encrypted -join ', ')"
    }
    New-Item -ItemType Directory -Path $Shared | Out-Null
    $manifest = [ordered]@{}
    foreach ($file in $files) {
        $source = Join-Path $Assets $file
        $target = Join-Path $Shared $file
        New-Item -ItemType Directory -Force -Path (Split-Path $target) | Out-Null
        $sha256 = Get-Sha256 $source
        if ($file -cin $free) {
            Move-Item -LiteralPath $source -Destination $target
            $manifest[$file] = [ordered]@{ Sha256 = $sha256; Encrypted = $false }
            continue
        }
        if (-not (Protect-File $source "$target.gz.enc")) {
            Remove-Item -LiteralPath $Shared -Recurse -Force
            throw "openssl could not encrypt $file, so the shared copy is not made."
        }
        # The plain file is not needed again, and removing it now keeps the
        # space the job needs to about one copy of the assets.
        Remove-Item -LiteralPath $source -Force
        $manifest[$file] = [ordered]@{ Sha256 = $sha256; Encrypted = $true }
    }
    $manifest | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $Shared $manifestName)
    Write-Host "The shared copy holds $($files.Count) files, $($encrypted.Count) of them encrypted: $($files -join ', ')"
    return
}

if (-not (Test-Path -LiteralPath $Shared -PathType Container)) {
    throw "There is no $Shared folder, so the shared copy was not downloaded. It comes from $workflow."
}
try {
    $manifestPath = Join-Path $Shared $manifestName
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        throw "The shared copy holds no $manifestName, so it was not made by $workflow."
    }
    $manifest = Get-Content -Raw -LiteralPath $manifestPath | ConvertFrom-Json -AsHashtable
    $wanted = @($Names ? ($Names | Where-Object { $_ }) : ($manifest.Keys | Sort-Object))

    $lacking = @($wanted | Where-Object { -not $manifest.ContainsKey($_) })
    if ($lacking.Count -gt 0) {
        throw "The shared copy does not hold $($lacking -join ', '). An asset a repository needs is added to steps/shared-assets.psd1, and $workflow run again."
    }
    $outside = @($wanted | Where-Object { [IO.Path]::IsPathRooted($_) -or $_ -match '(^|[\\/])\.\.([\\/]|$)' })
    if ($outside.Count -gt 0) {
        throw "The shared copy names files outside the assets folder, so nothing is restored: $($outside -join ', ')"
    }
    $encrypted = @($wanted | Where-Object { $manifest[$_].Encrypted })
    if ($encrypted.Count -gt 0 -and -not $hasKey) {
        throw "CACHE_ENCRYPTION_KEY is not set, so these files from the shared copy cannot be decrypted: $($encrypted -join ', '). The step that restores the copy sets it from the CACHE_ENCRYPTION_KEY secret."
    }
    if ($encrypted.Count -gt 0 -and -not $hasOpenssl) {
        throw "openssl is not on the PATH, so these files from the shared copy cannot be decrypted: $($encrypted -join ', ')"
    }

    New-Item -ItemType Directory -Force -Path $Assets | Out-Null
    $failed = @()
    $absent = @()
    foreach ($name in $wanted) {
        $target = Join-Path $Assets $name
        $partial = "$target.partial"
        New-Item -ItemType Directory -Force -Path (Split-Path $target) | Out-Null
        $source = Join-Path $Shared ($manifest[$name].Encrypted ? "$name.gz.enc" : $name)
        if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
            $absent += $name
            continue
        }
        if ($manifest[$name].Encrypted) {
            $done = Unprotect-File $source $partial
            # Removed straight away, so the job holds about one copy of the
            # assets at a time.
            Remove-Item -LiteralPath $source -Force -ErrorAction SilentlyContinue
        } else {
            Move-Item -LiteralPath $source -Destination $partial -Force
            $done = $true
        }
        if ($done -and (Get-Sha256 $partial) -eq $manifest[$name].Sha256) {
            Move-Item -LiteralPath $partial -Destination $target -Force
        } else {
            Remove-Item -LiteralPath $partial -Force -ErrorAction SilentlyContinue
            $failed += $name
        }
    }
    $problems = @()
    if ($absent.Count -gt 0) {
        $problems += "The shared copy lists these files but does not hold them in the form this step reads, as when another version of $workflow made it: $($absent -join ', ')."
    }
    if ($failed.Count -gt 0) {
        $problems += "These files from the shared copy did not restore to the bytes that were saved: $($failed -join ', '). CACHE_ENCRYPTION_KEY may not be the key they were saved with."
    }
    if ($problems.Count -gt 0) {
        throw "$($problems -join ' ') Nothing is downloaded in their place, so run $workflow again."
    }
    Write-Host "Restored from the shared copy: $($wanted -join ', ')"
} finally {
    Remove-Item -LiteralPath $Shared -Recurse -Force -ErrorAction SilentlyContinue
}
