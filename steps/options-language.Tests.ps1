# Tests for steps/options-language.ps1. Run with:
# Invoke-Pester ./steps/options-language.Tests.ps1
#
# The entries are read from JSON, as nightly-publish.configure.ps1 reads
# ci/options.json.

BeforeAll {
    $script:Step = Join-Path $PSScriptRoot 'options-language.ps1'

    function Get-Language([string]$Json) {
        & $script:Step -Options ($Json | ConvertFrom-Json)
    }
}

Describe 'options-language.ps1' {

    It 'gives the language the entries name, in lower case' {
        Get-Language '[{"Name": "a", "Language": "Java"}, {"Name": "b", "Language": "java"}]' | Should -BeExactly 'java'
    }

    It 'reads past an entry that names no language' {
        Get-Language '[{"Name": "a"}, {"Name": "b", "Language": "node"}]' | Should -BeExactly 'node'
    }

    It 'gives nothing when no entry names a language' {
        Get-Language '[{"Name": "a"}, {"Name": "b"}]' | Should -BeExactly ''
    }

    It 'stops when the entries name different languages' {
        { Get-Language '[{"Name": "a", "Language": "node"}, {"Name": "b", "Language": "python"}]' } |
            Should -Throw '*more than one language: node, python*'
    }

    It 'stops when the language is not a plain word, such as <Language>' -ForEach @(
        @{ Language = "java\n" }
        @{ Language = 'java; exit 1' }
        @{ Language = "java' -Publish" }
        @{ Language = 'c++' }
    ) {
        $json = @(@{ Name = 'a'; Language = $Language }) | ConvertTo-Json -AsArray
        { Get-Language $json } | Should -Throw '*not a plain word*'
    }
}
