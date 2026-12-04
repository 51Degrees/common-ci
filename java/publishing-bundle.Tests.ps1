# Tests for java/publishing-bundle.ps1.
#
# Each bundle is written by Java's ZipOutputStream, as the publishing plugin
# writes it, so every entry is followed by a data descriptor.

BeforeAll {
    . (Join-Path $PSScriptRoot 'publishing-bundle.ps1')

    $script:Root = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid().ToString())
    New-Item -ItemType Directory -Path $Root | Out-Null
    $script:MakeBundle = Join-Path $Root 'MakeBundle.java'
    Set-Content -Path $MakeBundle -Value @'
import java.io.FileOutputStream;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;
public class MakeBundle {
    public static void main(String[] args) throws Exception {
        try (ZipOutputStream zip = new ZipOutputStream(new FileOutputStream(args[0]))) {
            for (int i = 1; i < args.length; i++) {
                zip.putNextEntry(new ZipEntry(args[i]));
                zip.write(args[i].getBytes("UTF-8"));
                zip.closeEntry();
            }
        }
    }
}
'@

    $script:Jar = 'com/51degrees/pipeline.core/4.6.2/pipeline.core-4.6.2.jar'
    $script:Pom = 'com/51degrees/pipeline.core/4.6.2/pipeline.core-4.6.2.pom'
    $script:LocalFiles = @(
        'com/51degrees/pipeline.core/maven-metadata-local.xml'
        'com/51degrees/pipeline.core/maven-metadata-local.xml.sha1'
        'com/51degrees/pipeline.core/4.6.2/_remote.repositories'
        'com/51degrees/.locks/pipeline.core.lock'
    )

    # A bundle in the test folder holding the entries named, each holding its
    # own name.
    function New-Bundle ([string]$Name, [string[]]$Entries) {
        $path = Join-Path $Root $Name
        java $MakeBundle $path @Entries
        if ($LASTEXITCODE -ne 0) { throw "MakeBundle failed for $Name" }
        return $path
    }

    # Where the central directory starts, read from the end of central
    # directory record, which closes a bundle that has no comment.
    function Get-CentralDirectoryOffset ([byte[]]$Bytes) {
        return [BitConverter]::ToUInt32($Bytes, $Bytes.Length - 22 + 16)
    }

    # Writes Bytes to Name in the test folder with the central directory
    # offset moved by Shift, and returns the path.
    function Save-Bundle ([string]$Name, [byte[]]$Bytes, [int]$Shift) {
        $offset = Get-CentralDirectoryOffset $Bytes
        [BitConverter]::GetBytes([uint32]($offset + $Shift)).CopyTo(
            $Bytes, $Bytes.Length - 22 + 16)
        $path = Join-Path $Root $Name
        [IO.File]::WriteAllBytes($path, $Bytes)
        return $path
    }

    # The names and contents of the bundle's entries, read from its central
    # directory.
    function Get-BundleEntries ([string]$Path) {
        $zip = [IO.Compression.ZipFile]::OpenRead($Path)
        try {
            foreach ($entry in $zip.Entries) {
                $reader = [IO.StreamReader]::new($entry.Open())
                try {
                    "$($entry.FullName)=$($reader.ReadToEnd())"
                } finally {
                    $reader.Dispose()
                }
            }
        } finally {
            $zip.Dispose()
        }
    }
}

AfterAll {
    Remove-Item -Recurse -Force $Root
}

Describe 'Copy-PublishingBundle' {
    It 'copies a bundle with no local repository files as it is' {
        $source = New-Bundle 'clean.zip' $Jar, $Pom
        $copy = Join-Path $Root 'clean-copy.zip'
        Copy-PublishingBundle $source $copy 6>$null
        (Get-FileHash $copy).Hash | Should -Be (Get-FileHash $source).Hash
    }

    It 'leaves out local repository files, their checksums and .locks, and keeps the rest' {
        $source = New-Bundle 'local.zip' (@($Jar) + $LocalFiles + @($Pom))
        $copy = Join-Path $Root 'local-copy.zip'
        Copy-PublishingBundle $source $copy 6>$null
        Get-BundleEntries $copy | Should -Be @("$Jar=$Jar", "$Pom=$Pom")
    }

    It 'leaves the source bundle as it was' {
        $source = New-Bundle 'source.zip' (@($Jar) + $LocalFiles)
        $hash = (Get-FileHash $source).Hash
        Copy-PublishingBundle $source (Join-Path $Root 'source-copy.zip') 6>$null
        (Get-FileHash $source).Hash | Should -Be $hash
    }

    It 'writes over a bundle already in the package folder' {
        $source = New-Bundle 'over.zip' (@($Jar) + $LocalFiles)
        $copy = Join-Path $Root 'over-copy.zip'
        Set-Content -Path $copy -Value 'not a zip'
        Copy-PublishingBundle $source $copy 6>$null
        Get-BundleEntries $copy | Should -Be @("$Jar=$Jar")
    }

    It 'writes to a folder whose name holds brackets, twice over' {
        $source = New-Bundle 'brackets.zip' (@($Jar) + $LocalFiles)
        $folder = New-Item -ItemType Directory -Path (Join-Path $Root 'package[1]')
        $copy = Join-Path $folder.FullName 'central-bundle.zip'
        Copy-PublishingBundle $source $copy 6>$null
        Copy-PublishingBundle $source $copy 6>$null
        Get-BundleEntries $copy | Should -Be @("$Jar=$Jar")
    }

    It 'takes paths relative to the PowerShell location' {
        New-Bundle 'relative.zip' (@($Jar) + $LocalFiles) | Out-Null
        Push-Location $Root
        try {
            Copy-PublishingBundle 'relative.zip' 'relative-copy.zip' 6>$null
        } finally {
            Pop-Location
        }
        Get-BundleEntries (Join-Path $Root 'relative-copy.zip') | Should -Be @("$Jar=$Jar")
    }
}

Describe 'Test-PublishingBundle' {
    It 'passes a copy with local repository files removed' {
        $source = New-Bundle 'stream.zip' (@($Jar) + $LocalFiles + @($Pom))
        $copy = Join-Path $Root 'stream-copy.zip'
        Copy-PublishingBundle $source $copy 6>$null
        { Test-PublishingBundle $copy } | Should -Not -Throw
    }

    It 'passes a copy with nothing removed' {
        $source = New-Bundle 'stream-clean.zip' $Jar, $Pom
        $copy = Join-Path $Root 'stream-clean-copy.zip'
        Copy-PublishingBundle $source $copy 6>$null
        { Test-PublishingBundle $copy } | Should -Not -Throw
    }

    It 'fails a bundle whose last entry has lost its data descriptor' {
        # What .NET 10 writes when an archive opened in Update mode is
        # disposed: the last entry's flags still say a descriptor follows,
        # but the central directory starts where the descriptor was.
        $source = New-Bundle 'lost.zip' $Jar, $Pom
        $bytes = [IO.File]::ReadAllBytes($source)
        $offset = Get-CentralDirectoryOffset $bytes
        [BitConverter]::ToUInt32($bytes, $offset - 16) | Should -Be 0x08074b50
        $cut = [byte[]]($bytes[0..($offset - 17)] + $bytes[$offset..($bytes.Length - 1)])
        $broken = Save-Bundle 'lost-broken.zip' $cut -16
        { Test-PublishingBundle $broken 2>$null } | Should -Throw '*cannot be read as a stream*'
    }

    It 'fails a bundle with bytes between entries that are no zip record' {
        # A stream reader takes such bytes as the end of the archive, so it
        # reads fewer entries than the central directory lists.
        $source = New-Bundle 'junk.zip' $Jar, $Pom
        $bytes = [IO.File]::ReadAllBytes($source)
        $offset = Get-CentralDirectoryOffset $bytes
        # The second entry's local header offset, in its central directory
        # entry, which follows the first one's fixed fields and name.
        $second = $offset + 46 + [BitConverter]::ToUInt16($bytes, $offset + 28) +
            [BitConverter]::ToUInt16($bytes, $offset + 30) +
            [BitConverter]::ToUInt16($bytes, $offset + 32)
        $at = [BitConverter]::ToUInt32($bytes, $second + 42)
        [BitConverter]::GetBytes([uint32]($at + 16)).CopyTo($bytes, $second + 42)
        $junk = [byte[]]::new(16)
        $padded = [byte[]]($bytes[0..($at - 1)] + $junk + $bytes[$at..($bytes.Length - 1)])
        $broken = Save-Bundle 'junk-broken.zip' $padded 16
        { Test-PublishingBundle $broken 2>$null } | Should -Throw '*cannot be read as a stream*'
    }

    It 'fails a bundle rewritten in Update mode, where this .NET breaks it' {
        # What build-package.ps1 did before: open the copy in Update mode and
        # dispose it, here with nothing removed. .NET 10 drops the last
        # entry's data descriptor. A .NET that writes the archive whole again
        # leaves nothing to fail, so the test is then inconclusive.
        $broken = New-Bundle 'update.zip' (@($Jar) + $LocalFiles + @($Pom))
        [IO.Compression.ZipFile]::Open($broken, 'Update').Dispose()
        java (Join-Path $PSScriptRoot 'ReadBundle.java') $broken *>$null
        if ($LASTEXITCODE -eq 0) {
            Set-ItResult -Inconclusive -Because "this .NET ($([Environment]::Version)) left the archive readable as a stream"
            return
        }
        { Test-PublishingBundle $broken 2>$null } | Should -Throw '*cannot be read as a stream*'
    }

    It 'gives its own message when native command errors stop the script' {
        # build-package.ps1 sets both, which would otherwise stop at java's
        # exit code before the message is written.
        $ErrorActionPreference = 'Stop'
        $PSNativeCommandUseErrorActionPreference = $true
        $notZip = Join-Path $Root 'native.zip'
        Set-Content -Path $notZip -Value 'not a zip'
        { Test-PublishingBundle $notZip 2>$null } | Should -Throw '*cannot be read as a stream*'
    }

    It 'fails a file that is not a zip' {
        $notZip = Join-Path $Root 'not.zip'
        Set-Content -Path $notZip -Value 'not a zip'
        { Test-PublishingBundle $notZip 2>$null } | Should -Throw '*cannot be read as a stream*'
    }
}
