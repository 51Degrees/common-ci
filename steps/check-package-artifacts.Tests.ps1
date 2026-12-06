# Tests for steps/check-package-artifacts.ps1. Run with:
# Invoke-Pester ./steps/check-package-artifacts.Tests.ps1
#
# The entries are read from JSON, as nightly-publish.build.ps1 reads
# ci/options.json.

BeforeAll {
    $script:Step = Join-Path $PSScriptRoot 'check-package-artifacts.ps1'

    function Get-Entries {
        '[
            {"Name": "Windows_x64", "PackageRequirement": true, "Image": "windows-latest"},
            {"Name": "Windows_x86", "PackageRequirement": true, "Image": "windows-latest"},
            {"Name": "Ubuntu_x64", "PackageRequirement": true, "Image": "ubuntu-latest"},
            {"Name": "Ubuntu_Debug", "Image": "ubuntu-latest"}
        ]' | ConvertFrom-Json
    }

    # A fresh, empty artifacts folder for one test, with the named entries'
    # package_<Name> folders filled with a file, as a real download leaves them.
    function New-Artifacts {
        param([string[]]$Arrived, [string[]]$Empty)
        $root = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        foreach ($name in $Arrived) {
            $folder = New-Item -ItemType Directory -Path (Join-Path $root "package_$name") -Force
            Set-Content -LiteralPath (Join-Path $folder 'native.lib') -Value 'x'
        }
        foreach ($name in $Empty) {
            New-Item -ItemType Directory -Path (Join-Path $root "package_$name") -Force | Out-Null
        }
        $root
    }
}

Describe 'check-package-artifacts.ps1' {

    It 'passes when every package entry''s files arrived' {
        $root = New-Artifacts -Arrived 'Windows_x64', 'Windows_x86', 'Ubuntu_x64'
        { & $script:Step -Options (Get-Entries) -ArtifactsPath $root -Publish $true } |
            Should -Not -Throw
    }

    It 'stops a publish build and names the entry whose files are missing' {
        $root = New-Artifacts -Arrived 'Windows_x64', 'Ubuntu_x64'
        { & $script:Step -Options (Get-Entries) -ArtifactsPath $root -Publish $true } |
            Should -Throw -ExpectedMessage '*Windows_x86*'
    }

    It 'names every missing entry' {
        $root = New-Artifacts -Arrived 'Windows_x64'
        $message = $null
        try { & $script:Step -Options (Get-Entries) -ArtifactsPath $root -Publish $true }
        catch { $message = $_.Exception.Message }
        $message | Should -Match 'Windows_x86'
        $message | Should -Match 'Ubuntu_x64'
    }

    It 'only warns, and does not stop, on a run that publishes nothing' {
        $root = New-Artifacts -Arrived 'Windows_x64', 'Ubuntu_x64'
        { & $script:Step -Options (Get-Entries) -ArtifactsPath $root -Publish $false } |
            Should -Not -Throw
    }

    It 'treats a folder that arrived empty as missing' {
        $root = New-Artifacts -Arrived 'Windows_x64', 'Ubuntu_x64' -Empty 'Windows_x86'
        { & $script:Step -Options (Get-Entries) -ArtifactsPath $root -Publish $true } |
            Should -Throw -ExpectedMessage '*Windows_x86*'
    }

    It 'ignores an entry that builds no package' {
        # Ubuntu_Debug has no PackageRequirement, so its absence is not a fault.
        $root = New-Artifacts -Arrived 'Windows_x64', 'Windows_x86', 'Ubuntu_x64'
        { & $script:Step -Options (Get-Entries) -ArtifactsPath $root -Publish $true } |
            Should -Not -Throw
    }

    It 'passes when no entry builds a package' {
        $entries = @(Get-Entries | Where-Object Name -eq 'Ubuntu_Debug')
        $root = New-Artifacts
        { & $script:Step -Options $entries -ArtifactsPath $root -Publish $true } |
            Should -Not -Throw
    }

    It 'passes a source repository whose packages carry no per-platform files' {
        # 51degrees-go and 51degrees-php have package entries but their Pre Build
        # builds nothing, so no package_<Name> folder arrives. None arriving is
        # a source repository, not a missing platform, so a publish is allowed.
        $root = New-Artifacts
        { & $script:Step -Options (Get-Entries) -ArtifactsPath $root -Publish $true } |
            Should -Not -Throw
    }
}
