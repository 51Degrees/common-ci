# Tests for how java/build-package.ps1 reports a sign-in to Azure that fails.
#
# The script runs in a folder of its own, laid out as a workflow's is, with
# mvn, gpg, az and the download it makes standing in for the real ones, so
# nothing is built, signed or downloaded.

BeforeAll {
    $script:Script = Join-Path $PSScriptRoot 'build-package.ps1'

    # The signing secrets the script checks for, as they were before.
    $script:Saved = @{}

    foreach ($name in 'JAVA_KEY_PGP_FILE', 'JAVA_GPG_KEY_PASSPHRASE',
        'CODE_SIGNING_KEY_VAULT_NAME', 'CODE_SIGNING_KEY_VAULT_URL',
        'CODE_SIGNING_KEY_VAULT_CLIENT_ID', 'CODE_SIGNING_KEY_VAULT_TENANT_ID',
        'CODE_SIGNING_KEY_VAULT_CLIENT_SECRET', 'CODE_SIGNING_KEY_VAULT_CERTIFICATE_NAME',
        'CODE_SIGNING_KEY_VAULT_CERTIFICATE_DATA') {
        $script:Saved += @{ $name = (Get-Item -Path "Env:$name" -ErrorAction SilentlyContinue).Value }
        Set-Item -Path "Env:$name" -Value 'test'
    }

    function mvn {
        $global:LASTEXITCODE = 0
        if ($args -contains 'help:evaluate') {
            return $global:LocalRepository
        }
    }
    function gpg { }
    # A sign-in that fails as Azure's answer made it fail, and a sign-out
    # that fails as it does with no account signed in.
    function az {
        if ($args[0] -eq 'login') { throw 'ERROR: JSON is invalid: Expecting value: line 1 column 1 (char 0)' }
        if ($args[0] -eq 'logout') { throw 'ERROR: There are no active accounts.' }
    }
    function Invoke-WebRequest { }
}

Describe 'java/build-package.ps1' {
    BeforeEach {
        $script:Work = Join-Path ([IO.Path]::GetTempPath()) "build-package-$([Guid]::NewGuid())"
        New-Item -ItemType Directory -Path (Join-Path $Work 'demo') | Out-Null
        $global:LocalRepository = Join-Path $Work 'm2'
        New-Item -ItemType Directory -Path (Join-Path $global:LocalRepository 'com/51degrees') | Out-Null
    }

    AfterEach {
        Remove-Item -Recurse -Force $Work
    }

    AfterAll {
        Remove-Variable -Scope Global -Name LocalRepository
        foreach ($entry in $Saved.GetEnumerator()) {
            if ($null -eq $entry.Value) {
                Remove-Item -Path "Env:$($entry.Key)"
            }
            else {
                Set-Item -Path "Env:$($entry.Key)" -Value $entry.Value
            }
        }
    }

    It 'stops with the sign-in error when the sign-in fails' {
        Push-Location $Work
        try {
            { & $script:Script -RepoName 'demo' -Version '1.0.0' } |
                Should -Throw '*JSON is invalid*'
        }
        finally {
            Pop-Location
        }
    }
}
