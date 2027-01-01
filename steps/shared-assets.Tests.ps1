# Tests for steps/shared-assets.ps1, which moves the assets into the shared
# copy, encrypting those that are not free, and takes them back out of a
# downloaded copy. Run with: Invoke-Pester ./steps/shared-assets.Tests.ps1
#
# The tests run the real openssl on files of random bytes. The key is a new
# random value for each run, held in the environment only.

BeforeAll {
    $script:Step = Join-Path $PSScriptRoot 'shared-assets.ps1'
    $script:Licensed = @('TAC-HashV41.hash', 'chargify.json', 'nested/51Degrees.csv')
    $script:Free = @('51Degrees-LiteV4.1.hash', 'ip-intelligence-evidence.yml')

    function New-RandomFile ([string]$Path, [int]$Size) {
        New-Item -ItemType Directory -Force -Path (Split-Path $Path) | Out-Null
        $bytes = [byte[]]::new($Size)
        [Security.Cryptography.RandomNumberGenerator]::Fill($bytes)
        [IO.File]::WriteAllBytes($Path, $bytes)
    }

    function Get-Hashes ([string]$Folder) {
        $hashes = @{}
        $root = (Resolve-Path -LiteralPath $Folder).Path
        foreach ($file in Get-ChildItem -LiteralPath $root -Recurse -File) {
            $name = [IO.Path]::GetRelativePath($root, $file.FullName) -replace '\\', '/'
            $hashes[$name] = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
        }
        $hashes
    }

    # The names of the files in the work folder's assets, in order.
    function Get-Restored {
        $assets = Join-Path $script:Work 'assets'
        if (-not (Test-Path -LiteralPath $assets)) { return @() }
        @((Get-Hashes $assets).Keys | Sort-Object)
    }

    # Moves the saved folder alone into a new work folder, as a job that
    # downloads the artifact.
    function Copy-ToNewJob {
        $job = Join-Path ([IO.Path]::GetTempPath()) "shared-assets-$(New-Guid)"
        New-Item -ItemType Directory -Path $job | Out-Null
        Copy-Item -Recurse -LiteralPath (Join-Path $script:Work 'shared-assets') -Destination $job
        Remove-Item -Recurse -Force $script:Work
        $script:Work = $job
    }

    # A folder whose openssl fails every time, for -Openssl failing.
    function New-FailingOpenssl {
        $folder = Join-Path ([IO.Path]::GetTempPath()) "shared-assets-openssl-$(New-Guid)"
        New-Item -ItemType Directory -Path $folder | Out-Null
        if ($IsWindows) {
            Set-Content -Path (Join-Path $folder 'openssl.cmd') -Value '@exit /b 1'
        } else {
            $file = Join-Path $folder 'openssl'
            Set-Content -Path $file -Value "#!/bin/sh`nexit 1"
            chmod +x $file
        }
        $folder
    }

    # Runs the step in the work folder with the key set, or without it. With
    # -Openssl missing, the PATH holds no openssl, and with -Openssl failing,
    # an openssl that fails.
    function Invoke-Step ([string]$Key, [switch]$Save, [string[]]$Names,
        [ValidateSet('', 'missing', 'failing')][string]$Openssl = '') {
        $before = $env:CACHE_ENCRYPTION_KEY
        $path = $env:PATH
        $env:CACHE_ENCRYPTION_KEY = $Key
        $fake = $null
        if ($Openssl -eq 'missing') { $env:PATH = $script:Work }
        if ($Openssl -eq 'failing') { $fake = New-FailingOpenssl; $env:PATH = $fake }
        Push-Location $script:Work
        try {
            if ($Save) {
                & $script:Step -Save 6>$null
            } elseif ($Names) {
                & $script:Step -Restore -Names $Names 6>$null
            } else {
                & $script:Step -Restore 6>$null
            }
        } finally {
            Pop-Location
            $env:CACHE_ENCRYPTION_KEY = $before
            $env:PATH = $path
            if ($fake) { Remove-Item -Recurse -Force $fake }
        }
    }

    function Get-Manifest {
        Get-Content -Raw (Join-Path $script:Work 'shared-assets/sha256.json') | ConvertFrom-Json -AsHashtable
    }
}

Describe 'shared-assets.ps1' {

    BeforeEach {
        $script:Key = [Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(32))
        $script:Work = Join-Path ([IO.Path]::GetTempPath()) "shared-assets-$(New-Guid)"
        foreach ($name in $script:Licensed + $script:Free) {
            New-RandomFile (Join-Path $script:Work "assets/$name") 70000
        }
        $script:Original = Get-Hashes (Join-Path $script:Work 'assets')
    }

    AfterEach {
        Remove-Item -Recurse -Force $script:Work -ErrorAction SilentlyContinue
    }

    Context 'saving' {

        It 'moves the free files in as they are and every other file only encrypted' {
            Invoke-Step $script:Key -Save
            $saved = Get-Hashes (Join-Path $script:Work 'shared-assets')
            foreach ($name in $script:Free) {
                $saved[$name] | Should -Be $script:Original[$name]
            }
            foreach ($name in $script:Licensed) {
                $saved.ContainsKey($name) | Should -BeFalse -Because "$name is saved only encrypted"
                $saved.ContainsKey("$name.gz.enc") | Should -BeTrue
            }
            # No saved file has the bytes of a file that is not free.
            $plain = @($script:Licensed | ForEach-Object { $script:Original[$_] })
            @($saved.Values | Where-Object { $_ -in $plain }) | Should -BeNullOrEmpty
            Get-Restored | Should -BeNullOrEmpty -Because 'the assets are moved, so the job holds one copy'
        }

        # Encrypted bytes do not compress, so a licensed file is compressed
        # before it is encrypted, and comes back as it was.
        It 'compresses a licensed file before it encrypts it' {
            $plain = Join-Path $script:Work 'assets/compressible.ipi'
            [IO.File]::WriteAllBytes($plain, [byte[]]::new(1MB))
            $hash = (Get-FileHash -LiteralPath $plain -Algorithm SHA256).Hash
            Invoke-Step $script:Key -Save
            (Get-Item -LiteralPath (Join-Path $script:Work 'shared-assets/compressible.ipi.gz.enc')).Length |
                Should -BeLessThan 64KB
            (Get-Manifest)['compressible.ipi'].Sha256 | Should -Be $hash
            Copy-ToNewJob
            Invoke-Step $script:Key -Names 'compressible.ipi'
            (Get-FileHash -LiteralPath (Join-Path $script:Work 'assets/compressible.ipi') -Algorithm SHA256).Hash |
                Should -Be $hash
        }
        It 'records the SHA-256 of every file, free or encrypted' {
            Invoke-Step $script:Key -Save
            $manifest = Get-Manifest
            @($manifest.Keys | Sort-Object) | Should -Be @(($script:Licensed + $script:Free) | Sort-Object)
            foreach ($name in $script:Free) {
                $manifest[$name].Sha256 | Should -Be $script:Original[$name]
                $manifest[$name].Encrypted | Should -BeFalse
            }
            foreach ($name in $script:Licensed) {
                $manifest[$name].Sha256 | Should -Be $script:Original[$name]
                $manifest[$name].Encrypted | Should -BeTrue
            }
        }

        It 'fails without the key when a file is not free, naming the files' {
            { Invoke-Step '' -Save } | Should -Throw '*CACHE_ENCRYPTION_KEY is not set*TAC-HashV41.hash*'
            Join-Path $script:Work 'shared-assets' | Should -Not -Exist
        }

        It 'fails without openssl when a file is not free' {
            { Invoke-Step $script:Key -Save -Openssl missing } | Should -Throw '*openssl is not on the PATH*'
            Join-Path $script:Work 'shared-assets' | Should -Not -Exist
        }

        It 'fails when openssl fails, naming the file and not the key' {
            $thrown = $null
            try { Invoke-Step $script:Key -Save -Openssl failing } catch { $thrown = "$_" }
            $thrown | Should -Match 'could not encrypt'
            $thrown | Should -Not -Match ([regex]::Escape($script:Key))
            Join-Path $script:Work 'shared-assets' | Should -Not -Exist
        }

        It 'saves free files alone without the key' {
            foreach ($name in $script:Licensed) {
                Remove-Item -LiteralPath (Join-Path $script:Work "assets/$name")
            }
            Invoke-Step '' -Save
            @((Get-Hashes (Join-Path $script:Work 'shared-assets')).Keys | Sort-Object) |
                Should -Be @(($script:Free + 'sha256.json') | Sort-Object)
        }

        It 'fails with no assets' {
            Remove-Item -Recurse -Force (Join-Path $script:Work 'assets')
            { Invoke-Step $script:Key -Save } | Should -Throw '*no assets folder*'
        }
    }

    Context 'restoring' {

        BeforeEach {
            Invoke-Step $script:Key -Save
            Copy-ToNewJob
        }

        It 'restores, with the key, the same bytes as the original files' {
            Invoke-Step $script:Key
            $restored = Get-Hashes (Join-Path $script:Work 'assets')
            $restored.Count | Should -Be $script:Original.Count
            foreach ($name in $script:Original.Keys) {
                $restored[$name] | Should -Be $script:Original[$name] -Because "$name comes back with the bytes it was saved with"
            }
            Join-Path $script:Work 'shared-assets' | Should -Not -Exist
        }

        It 'restores only the named assets' {
            Invoke-Step $script:Key -Names $script:Free[0], $script:Licensed[0]
            Get-Restored | Should -Be @(@($script:Free[0], $script:Licensed[0]) | Sort-Object)
            Join-Path $script:Work 'shared-assets' | Should -Not -Exist
        }

        It 'restores named free assets without the key' {
            Invoke-Step '' -Names $script:Free
            Get-Restored | Should -Be @($script:Free | Sort-Object)
        }

        It 'fails naming an asset the copy does not hold, and restores nothing' {
            { Invoke-Step $script:Key -Names $script:Free[0], 'Missing.hash' } |
                Should -Throw '*does not hold Missing.hash*steps/shared-assets.psd1*'
            Get-Restored | Should -BeNullOrEmpty
            Join-Path $script:Work 'shared-assets' | Should -Not -Exist
        }

        It 'fails without the key, naming the encrypted files and restoring nothing' {
            $thrown = $null
            try { Invoke-Step '' } catch { $thrown = "$_" }
            $thrown | Should -Match 'CACHE_ENCRYPTION_KEY is not set'
            foreach ($name in $script:Licensed) {
                $thrown | Should -Match ([regex]::Escape($name))
            }
            Get-Restored | Should -BeNullOrEmpty
            Join-Path $script:Work 'shared-assets' | Should -Not -Exist
        }

        It 'fails with another key without printing either key' {
            $other = [Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(32))
            $thrown = $null
            try { Invoke-Step $other } catch { $thrown = "$_" }
            $thrown | Should -Match 'did not restore to the bytes that were saved'
            $thrown | Should -Not -Match ([regex]::Escape($script:Key))
            $thrown | Should -Not -Match ([regex]::Escape($other))
            foreach ($name in $script:Licensed) {
                Join-Path $script:Work "assets/$name" | Should -Not -Exist
            }
            Join-Path $script:Work 'shared-assets' | Should -Not -Exist
        }

        It 'fails naming an encrypted file that is cut short, and leaves no partial file' {
            $short = Join-Path $script:Work "shared-assets/$($script:Licensed[0]).gz.enc"
            $bytes = [IO.File]::ReadAllBytes($short)
            [IO.File]::WriteAllBytes($short, $bytes[0..($bytes.Length - 40)])
            { Invoke-Step $script:Key } | Should -Throw "*$($script:Licensed[0])*"
            Join-Path $script:Work "assets/$($script:Licensed[0])" | Should -Not -Exist
            Join-Path $script:Work "assets/$($script:Licensed[0]).partial" | Should -Not -Exist
        }

        It 'fails naming a free file whose bytes changed' {
            New-RandomFile (Join-Path $script:Work "shared-assets/$($script:Free[0])") 70000
            { Invoke-Step $script:Key } | Should -Throw "*$($script:Free[0])*"
            Join-Path $script:Work "assets/$($script:Free[0])" | Should -Not -Exist
        }

        It 'fails naming a file the folder lacks' {
            Remove-Item -LiteralPath (Join-Path $script:Work "shared-assets/$($script:Free[1])")
            { Invoke-Step $script:Key } | Should -Throw "*$($script:Free[1])*"
        }

        # A copy in another form, as one made by another version of the
        # workflow, is told apart from one that does not decrypt.
        It 'fails naming an encrypted file the folder holds in another form' {
            Rename-Item -LiteralPath (Join-Path $script:Work "shared-assets/$($script:Licensed[0]).gz.enc") -NewName "$([IO.Path]::GetFileName($script:Licensed[0])).enc"
            { Invoke-Step $script:Key } | Should -Throw "*does not hold them in the form this step reads*$($script:Licensed[0])*"
        }

        It 'restores nothing when the copy names a file outside the assets folder' {
            $manifestPath = Join-Path $script:Work 'shared-assets/sha256.json'
            $manifest = Get-Manifest
            $manifest['../outside.bin'] = $manifest[$script:Licensed[0]]
            $manifest | ConvertTo-Json | Set-Content -LiteralPath $manifestPath
            { Invoke-Step $script:Key } | Should -Throw '*outside the assets folder*../outside.bin*'
            Get-Restored | Should -BeNullOrEmpty
            Join-Path $script:Work 'outside.bin' | Should -Not -Exist
            Join-Path $script:Work 'shared-assets' | Should -Not -Exist
        }

        It 'fails without openssl, restoring nothing' {
            { Invoke-Step $script:Key -Openssl missing } | Should -Throw '*openssl is not on the PATH*'
            Get-Restored | Should -BeNullOrEmpty
        }

        It 'fails when the copy holds no list of its files' {
            Remove-Item -LiteralPath (Join-Path $script:Work 'shared-assets/sha256.json')
            { Invoke-Step $script:Key } | Should -Throw '*holds no sha256.json*'
            Join-Path $script:Work 'shared-assets' | Should -Not -Exist
        }

        It 'fails naming the workflow when nothing was downloaded' {
            Remove-Item -Recurse -Force (Join-Path $script:Work 'shared-assets')
            { Invoke-Step $script:Key } | Should -Throw '*Nightly Shared Assets*'
        }
    }
}

Describe 'The Nightly Shared Assets workflow' {

    BeforeAll {
        $script:Workflow = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot '../.github/workflows/nightly-shared-assets.yml')
        $script:Shared = @((Import-PowerShellDataFile -Path (Join-Path $PSScriptRoot 'shared-assets.psd1')).Assets)
        $script:FreeAssets = @((Import-PowerShellDataFile -Path (Join-Path $PSScriptRoot 'free-assets.psd1')).Keys)
    }

    # The first nightly of any repository starts at 00:35 UTC.
    It 'runs once a day before 00:35 UTC, and by hand, and on nothing else' {
        $on = ($script:Workflow -split '(?m)^on:\s*$', 2)[1] -split '(?m)^\S', 2 | Select-Object -First 1
        $crons = @([regex]::Matches($on, "cron: '(\d+) (\d+) \* \* \*'"))
        $crons.Count | Should -Be 1
        [int]$crons[0].Groups[2].Value | Should -Be 0
        [int]$crons[0].Groups[1].Value | Should -BeLessThan 35
        $on | Should -Match '(?m)^  workflow_dispatch:'
        @([regex]::Matches($on, '(?m)^  ([a-z_]+):') | ForEach-Object { $_.Groups[1].Value } | Sort-Object) |
            Should -Be @('schedule', 'workflow_dispatch')
    }

    It 'downloads every asset in the list, then encrypts, then publishes the shared-assets artifact for two days' {
        $script:Workflow | Should -Match '(?s)Import-PowerShellDataFile \./steps/shared-assets\.psd1.*fetch-assets\.ps1 -Download -Assets \$assets.*shared-assets\.ps1 -Save.*uses: actions/upload-artifact@'
        $script:Workflow | Should -Match '(?m)^\s+name: shared-assets\s*$'
        $script:Workflow | Should -Match '(?m)^\s+path: shared-assets\s*$'
        $script:Workflow | Should -Match '(?m)^\s+retention-days: 2\s*$'
        $script:Workflow | Should -Match '(?m)^\s+if-no-files-found: error\s*$'
    }

    # steps/fetch-assets.ps1 downloads a free file from the data repository
    # and knows each licensed one by name.
    It 'lists only assets that steps/fetch-assets.ps1 can download' {
        $fetch = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'fetch-assets.ps1')
        foreach ($asset in $script:Shared) {
            if ($asset -cin $script:FreeAssets) { continue }
            $fetch | Should -Match ([regex]::Escape("`"$asset`" {")) -Because "the step downloads $asset"
        }
    }

    It 'lists every free asset' {
        foreach ($asset in $script:FreeAssets) {
            $asset | Should -BeIn $script:Shared
        }
    }
}

Describe 'prefetch_assets restoring only some assets' {
    It 'restores the assets it is given, or every asset when given none' {
        $action = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot '..' '.github' 'actions' 'prefetch_assets' 'action.yml')
        $action | Should -Match "(?m)^  assets:(\r?\n    .*)*\r?\n    default: ''"
        $action | Should -Match '_51DEGREES_ASSETS: \$\{\{ inputs\.assets \}\}'
        $action | Should -Match 'shared-assets\.ps1" -Restore -Names \$names'
        $action | Should -Match '(?s)if \(\$names\.Count -gt 0\).*else.*shared-assets\.ps1" -Restore\r?\n'
    }
}
Describe '<_> restoring the shared copy' -ForEach @('.github/actions/prefetch_assets', 'actions/fetch-assets') {

    BeforeAll {
        $script:Action = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot '..' $_ 'action.yml')
        $script:Steps = @{}
        foreach ($step in $script:Action -split '(?m)^    - name: ') {
            $script:Steps[($step -split '\r?\n')[0].Trim()] = $step
        }
    }

    It 'finds the run on the branch it is given, with the token it is given' {
        $find = $script:Steps['Find the shared assets']
        $find | Should -Match 'GH_TOKEN: \$\{\{ inputs\.github-token \}\}'
        $find | Should -Match '_51DEGREES_BRANCH: \$\{\{ inputs\.common-ci-branch \}\}'
        $find | Should -Match 'find-shared-assets\.ps1" -Branch \$env:_51DEGREES_BRANCH'
        $script:Action | Should -Match "(?m)^  common-ci-branch:(\r?\n    .*)*\r?\n    default: main\s*$"
    }

    It 'downloads the artifact of that run from common-ci, <_>' -ForEach @('Download the shared assets', 'Download the shared assets again') {
        $download = $script:Steps[$_]
        $download | Should -Match 'uses: actions/download-artifact@'
        $download | Should -Match '(?m)^\s+name: shared-assets\s*$'
        $download | Should -Match '(?m)^\s+path: shared-assets\s*$'
        $download | Should -Match '(?m)^\s+repository: 51Degrees/common-ci\s*$'
        $download | Should -Match 'run-id: \$\{\{ steps\.find\.outputs\.run-id \}\}'
        $download | Should -Match 'github-token: \$\{\{ inputs\.github-token \}\}'
    }

    It 'downloads it again only when the first download fails, and fails when the second does' {
        $first = $script:Steps['Download the shared assets']
        $first | Should -Match '(?m)^\s+id: download\s*$'
        $first | Should -Match '(?m)^\s+continue-on-error: true\s*$'
        $again = $script:Steps['Download the shared assets again']
        $again | Should -Match "(?m)^\s+if: (steps\.source\.outputs\.download != 'true' && )?steps\.download\.outcome == 'failure'\s*$"
        $again | Should -Not -Match 'continue-on-error'
    }

    # The steps for the cloud service, which run only when it gives the data
    # file license, are left out.
    It 'restores and checks the copy with the encryption key, and downloads and saves nothing else' {
        $script:Action | Should -Match '(?s)- name: Find the shared assets.*- name: Download the shared assets\r?\n.*- name: Download the shared assets again.*- name: Restore the (shared )?assets'
        $script:Action | Should -Match 'shared-assets\.ps1" -Restore'
        $shared = @($script:Steps.Values | Where-Object { $_ -notmatch "download == 'true'" }) -join "`n"
        $shared | Should -Not -Match 'actions/cache|fetch-assets\.ps1|distributor\.51degrees\.com'
    }
}