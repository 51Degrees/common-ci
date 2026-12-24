param(
    [Parameter(Mandatory)][string]$RepoName,
    [Parameter(Mandatory)][string]$Version,
    [string]$Name,
    [string[]]$ExtraArgs,
    # Folders to set the version in, relative to the repository. A repository
    # whose root pom.xml is not the parent of its package trees lists each tree.
    [string[]]$VersionPaths = @('.')
)
$ErrorActionPreference = "Stop"
$PSNativeCommandUseErrorActionPreference = $true

# The packages are signed with the signing secrets, which the job that signs
# exports under these names. Each is read at the point of use below.
foreach ($name in 'JAVA_KEY_PGP_FILE', 'JAVA_GPG_KEY_PASSPHRASE',
    'CODE_SIGNING_KEY_VAULT_NAME', 'CODE_SIGNING_KEY_VAULT_URL',
    'CODE_SIGNING_KEY_VAULT_CLIENT_ID', 'CODE_SIGNING_KEY_VAULT_TENANT_ID',
    'CODE_SIGNING_KEY_VAULT_CLIENT_SECRET', 'CODE_SIGNING_KEY_VAULT_CERTIFICATE_NAME',
    'CODE_SIGNING_KEY_VAULT_CERTIFICATE_DATA') {
    if ([string]::IsNullOrWhiteSpace((Get-Item -Path "Env:$name" -ErrorAction SilentlyContinue).Value)) {
        throw "$name is not set, so the packages cannot be signed."
    }
}

$packagePath = New-Item -ItemType directory -Force -Path package
$mvnLocalRepo = mvn help:evaluate -Dexpression="settings.localRepository" -q -DforceStdout
$mvnSettings = "$PWD/java/settings.xml"

Write-Host "Entering '$RepoName'"
Push-Location $RepoName
try {
    foreach ($versionPath in $VersionPaths) {
        Write-Host "Setting package version to '$Version' in '$versionPath'"
        Push-Location $versionPath
        try {
            mvn versions:set --batch-mode --no-transfer-progress "-DnewVersion=$Version"
        } finally {
            Pop-Location
        }
    }

    Write-Host "Writing certificate chain"
    $vaultCertChain = "$PWD/certchain.pem"
    Set-Content -Path $vaultCertChain -Value $env:CODE_SIGNING_KEY_VAULT_CERTIFICATE_DATA

    $jcaDownloadLink = "https://github.com/ebourg/jsign/releases/download/6.0/jsign-6.0.jar"
    $jcaProviderJar = "$PWD/jsign.jar"
    Write-Host "Downloading $jcaDownloadLink to $jcaProviderJar"
    Invoke-WebRequest $jcaDownloadLink -OutFile $jcaProviderJar

    Write-Host "Importing PGP file"
    $pgpFile = "Java Maven GPG Key Private.pgp"
    Set-Content -Path $pgpFile -Value $env:JAVA_KEY_PGP_FILE
    Write-Output $env:JAVA_GPG_KEY_PASSPHRASE | gpg --import --batch --yes --passphrase-fd 0 $pgpFile
    gpg --list-keys

    try {
        # Azure's sign-in sometimes gives no usable answer, so it is asked up to
        # three times. The last failure ends the build.
        for ($try = 1; ; $try++) {
            try {
                az login --service-principal --allow-no-subscriptions `
                    --username $env:CODE_SIGNING_KEY_VAULT_CLIENT_ID `
                    --password $env:CODE_SIGNING_KEY_VAULT_CLIENT_SECRET `
                    --tenant $env:CODE_SIGNING_KEY_VAULT_TENANT_ID
                break
            } catch {
                if ($try -eq 3) { throw "Signing in to Azure for code signing failed $try times. The last error is above." }
                Write-Host "Signing in to Azure for code signing failed, try $try of 3. Trying again in 20 seconds."
                Start-Sleep -Seconds 20
            }
        }

        $vaultAccessToken = (az account get-access-token --resource "https://vault.azure.net" --tenant $env:CODE_SIGNING_KEY_VAULT_TENANT_ID | ConvertFrom-Json).accessToken

        Write-Host "Deploying '$Name' locally"
        mvn deploy --batch-mode --no-transfer-progress --settings $mvnSettings $ExtraArgs `
            "-DskipTests" `
            "-Dskippackagesign=false" `
            "-Dgpg.passphrase=$env:JAVA_GPG_KEY_PASSPHRASE" `
            "-DkeyvaultJcaJar=$jcaProviderJar" `
            "-DkeyvaultVaultName=$env:CODE_SIGNING_KEY_VAULT_NAME" `
            "-DkeyvaultUrl=$env:CODE_SIGNING_KEY_VAULT_URL" `
            "-DkeyvaultClientId=$env:CODE_SIGNING_KEY_VAULT_CLIENT_ID" `
            "-DkeyvaultTenant=$env:CODE_SIGNING_KEY_VAULT_TENANT_ID" `
            "-DkeyvaultClientSecret=$env:CODE_SIGNING_KEY_VAULT_CLIENT_SECRET" `
            "-DkeyvaultCertName=$env:CODE_SIGNING_KEY_VAULT_CERTIFICATE_NAME" `
            "-DkeyvaultCertChain=$vaultCertChain" `
            "-DkeyvaultAccessToken=$vaultAccessToken" `
            "-DskipPublishing=true"
    } finally {
        # A failed sign-out would hide the error that ended the block above.
        try { az logout } catch { Write-Host "Signing out of Azure failed: $_" }
    }

    Write-Host "Maven local 51d repo contents:"
    Get-ChildItem "$mvnLocalRepo/com/51degrees"
    
    Write-Host "Copying 51degrees packages from local repo"
    Copy-Item -Recurse $mvnLocalRepo/com/51degrees $packagePath

    # A reactor that holds several publishing trees writes one bundle for all of
    # them, under the first tree, so look for it below the repository folder.
    Write-Host "Copying publishing bundle"
    $bundles = @(Get-ChildItem -Recurse -File -Filter central-bundle.zip |
        Where-Object { $_.Directory.Name -eq 'central-publishing' })
    if ($bundles.Count -ne 1) {
        $found = if ($bundles) { ": $($bundles.FullName -join ', ')" } else { '' }
        throw "Expected exactly one central-publishing/central-bundle.zip below '$RepoName' but found $($bundles.Count)$found"
    }
    Write-Host "Found $($bundles[0].FullName)"
    Copy-Item $bundles[0].FullName $packagePath

    # Maven 3.10 writes local repository files into the staging directory, the
    # publishing plugin bundles them, and Central rejects the bundle because of them.
    Write-Host "Removing local repository files from the publishing bundle"
    $localRepoFiles = 'maven-metadata-local.xml', '_remote.repositories'
    $bundle = [System.IO.Compression.ZipFile]::Open("$packagePath/central-bundle.zip", 'Update')
    try {
        foreach ($entry in @($bundle.Entries)) {
            $parts = $entry.FullName -split '[\\/]'
            $name = $parts[-1]
            # Each file is matched together with its checksums, e.g. _remote.repositories.sha1
            if ($parts -contains '.locks' -or $localRepoFiles.Where({ $name -eq $_ -or $name.StartsWith("$_.") })) {
                Write-Host "Removing $($entry.FullName)"
                $entry.Delete()
            }
        }
    } finally {
        $bundle.Dispose()
    }
} finally {
    Write-Host "Leaving '$RepoName'"
    Pop-Location
}
