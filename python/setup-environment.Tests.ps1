# Tests for the Python version check in python/setup-environment.ps1. Stand-ins
# for python and pip mean nothing is installed. Where python3.14 and
# python3.14t are on the PATH, the same checks also run against them. Run with:
# Invoke-Pester ./python/setup-environment.Tests.ps1

BeforeDiscovery {
    # The path of $Name when it is on the PATH and runs, meaning --version
    # prints a Python version. A runner can have a name on the PATH that
    # does not run, such as a link to a file that is not there.
    function Find-Interpreter([string]$Name) {
        $command = Get-Command $Name -CommandType Application -ErrorAction Ignore
        if (-not $command) { return $null }
        $path = $command[0].Source
        # A link to a missing file is not run, as PowerShell would hand it to
        # the desktop opener, which fails or is not there.
        $target = (Get-Item $path -Force).ResolveLinkTarget($true)
        if ($target -and -not $target.Exists) { return $null }
        try { $output = & $path --version 2>&1 } catch { return $null }
        # Line by line, so a warning printed before the version does not hide it.
        if (-not ($output -match '^Python \d')) { return $null }
        return $path
    }

    $standard = Find-Interpreter python3.14
    # On a free-threaded install, python3.14 can be a link to python3.14t.
    if ($standard -and (& $standard -c "print(__import__('sysconfig').get_config_var('Py_GIL_DISABLED'))") -eq '1') {
        $standard = $null
    }
    $freeThreaded = Find-Interpreter python3.14t
}

BeforeAll {
    $script:Script = Join-Path $PSScriptRoot 'setup-environment.ps1'

    # Global, because $script: in the stand-ins below would name the scope of
    # setup-environment.ps1 when it calls them.
    $global:SetupEnvironmentRunner = @{}

    # A runner whose python is $Version, and the free-threaded build when
    # $GilDisabled is '1'. The standard build gives '0', or 'None' before 3.13.
    function Set-Runner([string]$Version, [string]$GilDisabled) {
        $global:SetupEnvironmentRunner.Interpreter = $null
        $global:SetupEnvironmentRunner.Version = $Version
        $global:SetupEnvironmentRunner.GilDisabled = $GilDisabled
    }

    # A runner whose python is the interpreter at $Path.
    function Set-Interpreter([string]$Path) {
        $global:SetupEnvironmentRunner.Interpreter = $Path
    }

    function python {
        if ($global:SetupEnvironmentRunner.Interpreter) {
            return & $global:SetupEnvironmentRunner.Interpreter @args
        }
        if ($args[0] -eq '--version') {
            if (-not $global:SetupEnvironmentRunner.Version) { return }
            return "Python $($global:SetupEnvironmentRunner.Version)"
        }
        if ($args[0] -eq '-c') { return $global:SetupEnvironmentRunner.GilDisabled }
        throw "Unexpected python call: $args"
    }

    function pip { }

    function Invoke-Check([string]$LanguageVersion) {
        & $script:Script -LanguageVersion $LanguageVersion -Dependencies 'x' | Out-Null
    }
}

AfterAll {
    Remove-Variable -Scope Global -Name SetupEnvironmentRunner
}

Describe 'setup-environment.ps1' {
    It 'passes a plain version on the standard build' {
        Set-Runner '3.14.10' '0'
        { Invoke-Check '3.14' } | Should -Not -Throw
    }

    It 'fails a plain version that does not match' {
        Set-Runner '3.13.5' '0'
        { Invoke-Check '3.14' } | Should -Throw 'Wrong Python version*'
    }

    It 'passes a t version on the free-threaded build' {
        Set-Runner '3.14.10' '1'
        { Invoke-Check '3.14t' } | Should -Not -Throw
    }

    It 'fails a t version on the standard build' {
        Set-Runner '3.14.10' '0'
        { Invoke-Check '3.14t' } | Should -Throw '*not the free-threaded build'
    }

    It 'fails a t version on a standard build that does not know the setting' {
        Set-Runner '3.14.10' 'None'
        { Invoke-Check '3.14t' } | Should -Throw '*not the free-threaded build'
    }

    It 'fails a version with an upper case T' {
        Set-Runner '3.14.10' '1'
        { Invoke-Check '3.14T' } | Should -Throw 'Wrong Python version*'
    }

    It 'fails when python reports no version' {
        Set-Runner '' '0'
        { Invoke-Check '3.14' } | Should -Throw 'Python in the environment did not report a version'
    }

    It 'fails a t version that does not match' {
        Set-Runner '3.13.5' '1'
        { Invoke-Check '3.14t' } | Should -Throw 'Wrong Python version*'
    }
}

Describe 'setup-environment.ps1 with real interpreters' {
    It 'passes 3.14t on python3.14t' -Skip:(-not $freeThreaded) -ForEach @{ Path = $freeThreaded } {
        Set-Interpreter $Path
        { Invoke-Check '3.14t' } | Should -Not -Throw
    }

    It 'fails 3.14t on python3.14' -Skip:(-not $standard) -ForEach @{ Path = $standard } {
        Set-Interpreter $Path
        { Invoke-Check '3.14t' } | Should -Throw '*not the free-threaded build'
    }

    It 'passes 3.14 on python3.14' -Skip:(-not $standard) -ForEach @{ Path = $standard } {
        Set-Interpreter $Path
        { Invoke-Check '3.14' } | Should -Not -Throw
    }
}
