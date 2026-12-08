# Tests for dotnet/build-package-nuget.ps1 and dotnet/build-package-nuspec.ps1.
# Run with: Invoke-Pester ./dotnet/build-package.Tests.ps1
#
# Both scripts call native tools and end with `exit`, so each run goes through a
# child pwsh whose `dotnet`, `nuget` and `NuGetKeyVaultSignTool` are stubs that
# record what they were asked to do. The signing tool needs the code signing
# secrets, which these tests do not have, so the stub is the only way to count
# the signing passes.

BeforeAll {
    $script:Pwsh = (Get-Process -Id $PID).Path
    $script:Nuget = Join-Path $PSScriptRoot 'build-package-nuget.ps1'
    $script:Nuspec = Join-Path $PSScriptRoot 'build-package-nuspec.ps1'

    $script:Runner = Join-Path $TestDrive 'runner.ps1'
    Set-Content -LiteralPath $script:Runner -Value @'
param($Script, $RepoName, $SolutionName, $NuspecPath, [switch]$SkipSigning, $Log)
$ErrorActionPreference = 'Stop'
foreach ($name in 'CODE_SIGNING_KEY_VAULT_URL', 'CODE_SIGNING_KEY_VAULT_CLIENT_ID',
    'CODE_SIGNING_KEY_VAULT_TENANT_ID', 'CODE_SIGNING_KEY_VAULT_CLIENT_SECRET',
    'CODE_SIGNING_KEY_VAULT_CERTIFICATE_NAME') {
    Set-Item -Path "Env:$name" -Value 'test'
}
function Record([string]$Line) { Add-Content -LiteralPath $Log -Value $Line }
function dotnet {
    if ($args[0] -eq 'pack') { Record 'pack' }
    if ($args[0] -eq 'tool') { Record 'tool' }
    $global:LASTEXITCODE = 0
}
function nuget { Record 'pack'; $global:LASTEXITCODE = 0 }
function NuGetKeyVaultSignTool {
    $i = [Array]::IndexOf($args, '-f')
    Record "sign $($args[$i + 1])"
    $global:LASTEXITCODE = 0
}
$parameters = @{ RepoName = $RepoName }
if ($SolutionName) { $parameters.SolutionName = $SolutionName }
if ($NuspecPath) { $parameters.NuspecPath = $NuspecPath }
if ($SkipSigning) { $parameters.SkipSigning = $true }
& $Script @parameters
exit $LASTEXITCODE
'@

    # Runs one build-package script in its own process and returns the calls the
    # stubs recorded. Each run gets its own folder, so a second run sees the
    # packages the first one left in the shared `package` folder.
    function Invoke-Pack {
        param(
            [Parameter(Mandatory)][string]$Script,
            [Parameter(Mandatory)][string]$RepoName,
            [string]$SolutionName,
            [string]$NuspecPath,
            [switch]$SkipSigning
        )
        $work = Join-Path $TestDrive (New-Guid)
        New-Item -ItemType Directory -Force -Path (Join-Path $work $RepoName) | Out-Null
        New-Item -ItemType Directory -Force -Path (Join-Path $work 'package') | Out-Null
        $log = Join-Path $work 'calls.log'
        Push-Location $work
        try {
            $output = & $script:Pwsh -NoProfile -File $script:Runner `
                -Script $Script -RepoName $RepoName -SolutionName $SolutionName `
                -NuspecPath $NuspecPath -SkipSigning:$SkipSigning -Log $log 2>&1 |
                Out-String
            $code = $LASTEXITCODE
        }
        finally {
            Pop-Location
        }
        @{
            Code = $code
            Output = $output
            Calls = @(if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log })
            Folder = $work
        }
    }

    # A solution that names one project. The pack stub does not build it, so the
    # project file itself need not exist.
    function New-Solution ([string]$Path, [string]$Project) {
        Set-Content -LiteralPath $Path -Value @"
Microsoft Visual Studio Solution File, Format Version 12.00
Project("{FAE04EC0-301F-11D3-BF4B-00C04F79EFBC}") = "$Project", "$Project\$Project.csproj", "{00000000-0000-0000-0000-000000000000}"
EndProject
"@
    }
}

Describe 'build-package-nuget.ps1 signs each package once' {

    It 'signs once for two solutions when every pass but the last defers' {
        $one = Join-Path $TestDrive 'one.sln'
        $two = Join-Path $TestDrive 'two.sln'
        New-Solution $one 'One'
        New-Solution $two 'Two'

        $first = Invoke-Pack -Script $script:Nuget -RepoName 'demo' `
            -SolutionName $one -SkipSigning
        $first.Code | Should -Be 0 -Because $first.Output

        $second = Invoke-Pack -Script $script:Nuget -RepoName 'demo' `
            -SolutionName $two
        $second.Code | Should -Be 0 -Because $second.Output

        $signs = @($first.Calls + $second.Calls | Where-Object { $_ -like 'sign *' })
        $signs.Count | Should -Be 1 -Because 'the first pass deferred and the last pass signed the folder once'
        $signs[0] | Should -BeLike '*package*.nupkg'
    }

    It 'does not sign or install the signing tool when told to skip' {
        $solution = Join-Path $TestDrive 'one.sln'
        New-Solution $solution 'One'

        $run = Invoke-Pack -Script $script:Nuget -RepoName 'demo' `
            -SolutionName $solution -SkipSigning

        $run.Code | Should -Be 0 -Because $run.Output
        @($run.Calls | Where-Object { $_ -like 'sign *' }).Count | Should -Be 0
        @($run.Calls | Where-Object { $_ -eq 'tool' }).Count | Should -Be 0
    }

    It 'still signs when no pass defers' {
        $solution = Join-Path $TestDrive 'one.sln'
        New-Solution $solution 'One'

        $run = Invoke-Pack -Script $script:Nuget -RepoName 'demo' `
            -SolutionName $solution

        $run.Code | Should -Be 0 -Because $run.Output
        @($run.Calls | Where-Object { $_ -like 'sign *' }).Count | Should -Be 1
    }
}

Describe 'build-package-nuspec.ps1 signs each package once' {

    It 'signs once when every pass but the last defers' {
        $nuspec = Join-Path $TestDrive 'one.nuspec'
        Set-Content -LiteralPath $nuspec -Value '<package />'

        $first = Invoke-Pack -Script $script:Nuspec -RepoName 'demo' `
            -NuspecPath $nuspec -SkipSigning
        $first.Code | Should -Be 0 -Because $first.Output

        $second = Invoke-Pack -Script $script:Nuspec -RepoName 'demo' `
            -NuspecPath $nuspec
        $second.Code | Should -Be 0 -Because $second.Output

        $signs = @($first.Calls + $second.Calls | Where-Object { $_ -like 'sign *' })
        $signs.Count | Should -Be 1 -Because 'the first pass deferred and the last pass signed the folder once'
    }

    It 'signs the folder with the system separator before the wildcard' {
        $nuspec = Join-Path $TestDrive 'one.nuspec'
        Set-Content -LiteralPath $nuspec -Value '<package />'

        $run = Invoke-Pack -Script $script:Nuspec -RepoName 'demo' `
            -NuspecPath $nuspec

        $run.Code | Should -Be 0 -Because $run.Output
        $expected = Join-Path (Join-Path $run.Folder 'package') '*.nupkg'
        @($run.Calls | Where-Object { $_ -like 'sign *' }) | Should -Be @("sign $expected")
    }

    # On Windows a hard-coded backslash is also the system separator, so the run
    # above cannot tell the two forms apart. The text can.
    It 'builds the signing path with Join-Path' {
        $text = Get-Content -Raw -LiteralPath $script:Nuspec
        $text | Should -Match "Join-Path\s+\`$PackagesFolder\s+'\*\.nupkg'"
        $text | Should -Not -Match '\\\*\.nupkg'
    }
}
