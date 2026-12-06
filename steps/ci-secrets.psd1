# The organization secrets that only CI uses, by the jobs that take them.
# steps/export-secrets.ps1 exports them, apart from those under Data and Cache,
# and the tests check the names against these lists. A secret that only CI uses
# has no _51DEGREES_ prefix, and its name says what it does.
@{
    # Every job that exports its secrets.
    Every = @(
        'CI_ACCESS_TOKEN'
    )

    # Only a job that publishes, by the language of the repository, which its
    # ci/options.json names. A language that publishes with none of these
    # takes none.
    Publish = @{
        dotnet = @(
            'NUGET_API_KEY'
            'PUBLISH_ACCESS_TOKEN'
        )
        java = @(
            'MAVEN_SETTINGS'
        )
        node = @(
            'NPM_AUTH_TOKEN'
        )
        python = @(
            'PYPI_TOKEN'
        )
    }

    # Only a job that signs, by language as under Publish.
    Sign = @{
        dotnet = @(
            'CODE_SIGNING_KEY_VAULT_CERTIFICATE_NAME'
            'CODE_SIGNING_KEY_VAULT_CLIENT_ID'
            'CODE_SIGNING_KEY_VAULT_CLIENT_SECRET'
            'CODE_SIGNING_KEY_VAULT_TENANT_ID'
            'CODE_SIGNING_KEY_VAULT_URL'
            'STRONG_NAME_KEY_BASE64'
        )
        java = @(
            'CODE_SIGNING_KEY_VAULT_CERTIFICATE_DATA'
            'CODE_SIGNING_KEY_VAULT_CERTIFICATE_NAME'
            'CODE_SIGNING_KEY_VAULT_CLIENT_ID'
            'CODE_SIGNING_KEY_VAULT_CLIENT_SECRET'
            'CODE_SIGNING_KEY_VAULT_NAME'
            'CODE_SIGNING_KEY_VAULT_TENANT_ID'
            'CODE_SIGNING_KEY_VAULT_URL'
            'JAVA_GPG_KEY_PASSPHRASE'
            'JAVA_KEY_PGP_FILE'
        )
    }

    # Only the step of the Nightly Shared Assets workflow that downloads the
    # data files, and the steps that run the data file update example tests,
    # which set it as _51DEGREES_LICENSE_KEY. The export never takes these
    # names, so no job carries them in its environment.
    Data = @(
        'LICENSE_KEY_V4TAC_IPIV4ENTERPRISE'
    )

    # Only the step of the Nightly Shared Assets workflow that encrypts the
    # licensed files of the shared copy, and the steps that decrypt them after
    # the copy is downloaded, with steps/shared-assets.ps1. The export never
    # takes these names, so no job, and no script of the calling repository,
    # carries them in its environment.
    Cache = @(
        'CACHE_ENCRYPTION_KEY'
    )
}
