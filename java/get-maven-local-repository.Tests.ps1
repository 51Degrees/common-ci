# Tests for java/get-maven-local-repository.ps1, and for where the Java
# package scripts ask it.
#
# The scripts run in a folder of their own, laid out as a workflow's is, with
# mvn, gpg, az and the download standing in for the real ones, so nothing is
# built, signed or downloaded.

BeforeAll {
    $script:Ask = Join-Path $PSScriptRoot 'get-maven-local-repository.ps1'
    $script:Build = Join-Path $PSScriptRoot 'build-package.ps1'
    $script:Install = Join-Path $PSScriptRoot 'install-package.ps1'

    # The signing secrets the build script checks for, as they were before.
    $script:Saved = @{}
    foreach ($name in 'JAVA_KEY_PGP_FILE', 'JAVA_GPG_KEY_PASSPHRASE',
        'CODE_SIGNING_KEY_VAULT_NAME', 'CODE_SIGNING_KEY_VAULT_URL',
        'CODE_SIGNING_KEY_VAULT_CLIENT_ID', 'CODE_SIGNING_KEY_VAULT_TENANT_ID',
        'CODE_SIGNING_KEY_VAULT_CLIENT_SECRET', 'CODE_SIGNING_KEY_VAULT_CERTIFICATE_NAME',
        'CODE_SIGNING_KEY_VAULT_CERTIFICATE_DATA') {
        $script:Saved += @{ $name = (Get-Item -Path "Env:$name" -ErrorAction SilentlyContinue).Value }
        Set-Item -Path "Env:$name" -Value 'test'
    }

    # The folder each mvn help:evaluate ran in, and what it answers, which
    # is the local repository unless a test sets another answer or a
    # failure.
    $global:EvaluatedIn = [System.Collections.Generic.List[string]]::new()

    function mvn {
        $global:LASTEXITCODE = 0
        if ($args -contains 'help:evaluate') {
            $global:EvaluatedIn.Add((Get-Location).Path)
            $global:LASTEXITCODE = $global:MavenExit
            return $global:MavenAnswer
        }
    }
    function gpg { }
    function az {
        if ($args[0] -eq 'account') { return '{ "accessToken": "test" }' }
    }
    function Invoke-WebRequest { }
}

AfterAll {
    Remove-Variable -Scope Global -Name EvaluatedIn, MavenAnswer, MavenExit, LocalRepository
    foreach ($entry in $Saved.GetEnumerator()) {
        if ($null -eq $entry.Value) {
            Remove-Item -Path "Env:$($entry.Key)"
        }
        else {
            Set-Item -Path "Env:$($entry.Key)" -Value $entry.Value
        }
    }
}

Describe 'the Java package scripts' {
    BeforeEach {
        $script:Work = Join-Path ([IO.Path]::GetTempPath()) "maven-local-$([Guid]::NewGuid())"
        New-Item -ItemType Directory -Path (Join-Path $Work 'demo') | Out-Null
        $global:LocalRepository = Join-Path $Work 'm2'
        New-Item -ItemType Directory -Path (Join-Path $LocalRepository 'com/51degrees') | Out-Null
        $global:MavenAnswer = @('', $LocalRepository)
        $global:MavenExit = 0
        $global:EvaluatedIn.Clear()
        Push-Location $Work
    }

    AfterEach {
        Pop-Location
        Remove-Item -Recurse -Force $Work
    }

    It 'build-package.ps1 asks Maven for its local repository inside the repository' {
        # The stand-ins write no publishing bundle, so the script stops
        # after the question this test is about.
        { & $Build -RepoName 'demo' -Version '1.0.0' } |
            Should -Throw '*central-bundle.zip*'
        $EvaluatedIn | Should -HaveCount 1
        $EvaluatedIn[0] | Should -Be (Join-Path $Work 'demo')
    }

    It 'install-package.ps1 asks Maven for its local repository inside the repository' {
        # The packages a build left, which the script copies.
        New-Item -ItemType Directory -Path (Join-Path $Work 'package/51degrees') | Out-Null
        & $Install -RepoName 'demo' | Out-Null
        $EvaluatedIn | Should -HaveCount 1
        $EvaluatedIn[0] | Should -Be (Join-Path $Work 'demo')
    }

    It 'gives the folder Maven answers with' {
        & $Ask | Should -Be $LocalRepository
    }

    It 'reports what Maven printed when it fails' {
        $global:MavenAnswer = @('[ERROR] Plugin org.apache.maven.plugins:maven-help-plugin could not be resolved')
        $global:MavenExit = 1
        { & $Ask } | Should -Throw '*exit code 1*maven-help-plugin could not be resolved*'
    }

    It 'refuses an answer that is not a folder' {
        $global:MavenAnswer = @("$LocalRepository$LocalRepository")
        { & $Ask } | Should -Throw "*isn't a folder*"
    }
}
