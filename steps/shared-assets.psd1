# The assets in the shared copy, which the Nightly Shared Assets workflow
# (.github/workflows/nightly-shared-assets.yml) downloads once a day and every
# repository restores. It is every asset that a repository's
# ci/fetch-assets.ps1 asks for. In GitHub Actions no other run downloads an
# asset, so one a repository needs must be named here.
@{
    Assets = @(
        'TAC-HashV41.hash'
        '51Degrees-EnterpriseIpiV41.ipi'
        '51Degrees.csv'
        '51Degrees-LiteV4.1.hash'
        '20000 Evidence Records.yml'
        '51Degrees-LiteIpiV41.ipi'
        '51Degrees-IPIV4AsnIpiV41.ipi'
        'ip-intelligence-evidence.yml'
    )
}
