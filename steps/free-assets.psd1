# The free data files and test evidence, which come from the data repository,
# https://github.com/51Degrees/data, by asset name and path in that
# repository. steps/fetch-assets.ps1 gets them from there, and
# steps/shared-assets.ps1 puts them in the shared copy as they are. Every
# other asset is encrypted in the shared copy.
@{
    '51Degrees-LiteV4.1.hash' = 'device-detection/51Degrees-LiteV4.1.hash'
    '20000 Evidence Records.yml' = 'device-detection/20000 Evidence Records.yml'
    '51Degrees-LiteIpiV41.ipi' = 'ip-intelligence/51Degrees-LiteV41.ipi'
    '51Degrees-IPIV4AsnIpiV41.ipi' = 'ip-intelligence/51Degrees-IPIV4AsnIpiV41.ipi'
    'ip-intelligence-evidence.yml' = 'ip-intelligence/evidence.yml'
}
