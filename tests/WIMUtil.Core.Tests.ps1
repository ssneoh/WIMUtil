BeforeAll {
    $script:ModulePath = Join-Path (Split-Path -Parent $PSScriptRoot) 'src\WIMUtil.Core.psm1'
    Import-Module $script:ModulePath -Force -DisableNameChecking
}

AfterAll {
    Remove-Module -Name 'WIMUtil.Core' -Force -ErrorAction SilentlyContinue
}

Describe 'Hash helpers' {
    It 'computes the SHA-256 of raw bytes' {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes('abc')
        Get-WimUtilBytesSha256 -Bytes $bytes | Should -Be 'BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD'
    }

    It 'computes the SHA-256 of a file' {
        $file = Join-Path $TestDrive 'sample.txt'
        [System.IO.File]::WriteAllText($file, 'abc')
        Get-WimUtilFileSha256 -Path $file | Should -Be 'BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD'
    }

    It 'throws when the file does not exist' {
        { Get-WimUtilFileSha256 -Path (Join-Path $TestDrive 'missing.txt') } | Should -Throw '*File not found*'
    }
}

Describe 'Quote-WimUtilPath' {
    It 'leaves paths without spaces unquoted' {
        Quote-WimUtilPath -Path 'C:\Media\install.wim' | Should -Be 'C:\Media\install.wim'
    }

    It 'quotes paths containing spaces' {
        Quote-WimUtilPath -Path 'C:\My Media\install.wim' | Should -Be '"C:\My Media\install.wim"'
    }

    It 'does not double-quote an already quoted path' {
        Quote-WimUtilPath -Path '"C:\My Media\install.wim"' | Should -Be '"C:\My Media\install.wim"'
    }
}

Describe 'Test-WimUtilDismSuccess' {
    It 'accepts exit code <Code>' -TestCases @(
        @{ Code = 0; Expected = $true },
        @{ Code = 3010; Expected = $true },
        @{ Code = 1; Expected = $false },
        @{ Code = 87; Expected = $false },
        @{ Code = 740; Expected = $false }
    ) {
        param($Code, $Expected)
        Test-WimUtilDismSuccess -ExitCode $Code | Should -Be $Expected
    }
}

Describe 'DISM image info parsing' {
    It 'extracts every image index from DISM output' {
        $output = @(
            'Deployment Image Servicing and Management tool',
            'Details for image : C:\Media\sources\install.wim',
            'Index : 1',
            'Name : Windows 11 Home',
            'Index : 2',
            'Name : Windows 11 Pro'
        )
        $indexes = ConvertFrom-WimUtilDismInfoOutput -Output $output
        $indexes.Count | Should -Be 2
        $indexes[0] | Should -Be 1
        $indexes[1] | Should -Be 2
    }

    It 'returns an empty list when no indexes are present' {
        $indexes = @(ConvertFrom-WimUtilDismInfoOutput -Output @('No index lines here'))
        $indexes.Count | Should -Be 0
    }

    It 'Get-WimUtilWimImageIndexes returns parsed indexes and throws on DISM failure' {
        $image = Join-Path $TestDrive 'install.wim'
        Set-Content -Path $image -Value 'fake'
        Mock Get-WimUtilDismInfoOutput -ModuleName 'WIMUtil.Core' {
            [pscustomobject]@{ ExitCode = 0; Output = @('Index : 1', 'Index : 2', 'Index : 3') }
        }
        Get-WimUtilWimImageIndexes -ImageFile $image | Should -Be @(1, 2, 3)

        Mock Get-WimUtilDismInfoOutput -ModuleName 'WIMUtil.Core' {
            [pscustomobject]@{ ExitCode = 87; Output = @('Error') }
        }
        { Get-WimUtilWimImageIndexes -ImageFile $image } | Should -Throw '*DISM failed*'
    }

    It 'throws when the image file does not exist' {
        { Get-WimUtilWimImageIndexes -ImageFile (Join-Path $TestDrive 'missing.wim') } | Should -Throw '*Image file not found*'
    }
}

Describe 'Path helpers' {
    It 'builds the OEM drivers directory' {
        Get-WimUtilDriversDirectory -WorkingDirectory 'C:\Media' | Should -Be 'C:\Media\Sources\$OEM$\$1\Drivers'
    }

    It 'builds the WinPE driver staging directory' {
        Get-WimUtilWinPeDriverDirectory -WorkingDirectory 'C:\Media' | Should -Be 'C:\Media\$WinpeDriver$'
    }

    It 'returns install.wim when present and install.esd when only ESD exists' {
        $work = Join-Path $TestDrive 'work-image'
        $sources = Join-Path $work 'sources'
        New-Item -ItemType Directory -Path $sources -Force | Out-Null

        Get-WimUtilInstallImagePath -WorkingDirectory $work | Should -BeNullOrEmpty

        $esd = Join-Path $sources 'install.esd'
        Set-Content -Path $esd -Value 'fake'
        Get-WimUtilInstallImagePath -WorkingDirectory $work | Should -Be $esd

        $wim = Join-Path $sources 'install.wim'
        Set-Content -Path $wim -Value 'fake'
        Get-WimUtilInstallImagePath -WorkingDirectory $work | Should -Be $wim
    }
}

Describe 'Copy-WimUtilDriverFolder' {
    It 'validates, clears the destination, and copies nested driver files' {
        $source = Join-Path $TestDrive 'driver-source\net'
        New-Item -ItemType Directory -Path $source -Force | Out-Null
        Set-Content -Path (Join-Path $source 'nic.inf') -Value '[Version]'
        Set-Content -Path (Join-Path (Split-Path -Parent $source) 'readme.txt') -Value 'info'

        $destination = Join-Path $TestDrive 'stage\WinpeDriver'
        New-Item -ItemType Directory -Path $destination -Force | Out-Null
        Set-Content -Path (Join-Path $destination 'stale.txt') -Value 'old'

        $count = Copy-WimUtilDriverFolder -SourceFolder (Split-Path -Parent $source) -Destination $destination
        $count | Should -Be 1
        Test-Path -LiteralPath (Join-Path $destination 'net\nic.inf') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $destination 'readme.txt') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $destination 'stale.txt') | Should -BeFalse
    }

    It 'rejects a folder with no .inf files and leaves the destination unchanged' {
        $source = Join-Path $TestDrive 'empty-source'
        New-Item -ItemType Directory -Path $source -Force | Out-Null
        Set-Content -Path (Join-Path $source 'note.txt') -Value 'x'

        $destination = Join-Path $TestDrive 'stage-untouched'
        New-Item -ItemType Directory -Path $destination -Force | Out-Null
        Set-Content -Path (Join-Path $destination 'keep.txt') -Value 'keep'

        { Copy-WimUtilDriverFolder -SourceFolder $source -Destination $destination } | Should -Throw '*No .inf driver files*'
        Test-Path -LiteralPath (Join-Path $destination 'keep.txt') | Should -BeTrue
    }
}

Describe 'Export-WimUtilOnlineDrivers' {
    BeforeEach {
        $script:dismExitCode = 0
        Mock Invoke-WimUtilDismCommand -ModuleName 'WIMUtil.Core' { return $script:dismExitCode }
    }

    It 'creates the destination and runs DISM export-driver' {
        $destination = Join-Path $TestDrive 'exported-drivers'
        Export-WimUtilOnlineDrivers -Destination $destination | Should -Be $destination
        Test-Path -LiteralPath $destination | Should -BeTrue
        Should -Invoke Invoke-WimUtilDismCommand -ModuleName 'WIMUtil.Core' -Times 1 -Exactly -ParameterFilter { $Arguments -match '/Online /Export-Driver' }
    }

    It 'quotes the destination when it contains spaces' {
        $destination = Join-Path $TestDrive 'exported drivers with spaces'
        Export-WimUtilOnlineDrivers -Destination $destination | Should -Be $destination
        Should -Invoke Invoke-WimUtilDismCommand -ModuleName 'WIMUtil.Core' -Times 1 -Exactly -ParameterFilter { $Arguments -match '/Destination:"' }
    }

    It 'throws when DISM fails' {
        $script:dismExitCode = 1
        { Export-WimUtilOnlineDrivers -Destination (Join-Path $TestDrive 'exported-fail') } | Should -Throw '*DISM exited with code 1*'
    }
}

Describe 'Convert-WimUtilEsdToWim' {
    It 'returns WIM paths unchanged' {
        Convert-WimUtilEsdToWim -ImageFile 'C:\Media\sources\install.wim' | Should -Be 'C:\Media\sources\install.wim'
    }

    Context 'with an ESD image' {
        BeforeEach {
            $script:esd = Join-Path $TestDrive ("install-" + [guid]::NewGuid().ToString('N') + '.esd')
            $script:expectedWim = [System.IO.Path]::ChangeExtension($script:esd, '.wim')
            Set-Content -Path $script:esd -Value 'fake-esd'

            $script:dismExitCode = 0
            Mock Invoke-WimUtilDismCommand -ModuleName 'WIMUtil.Core' { return $script:dismExitCode }
            Mock Get-WimUtilWimImageIndexes -ModuleName 'WIMUtil.Core' { return @(1, 2) }
        }

        It 'exports every index to WIM and removes the ESD' {
            $messages = New-Object System.Collections.Generic.List[string]
            $result = Convert-WimUtilEsdToWim -ImageFile $script:esd -OnStatus { param($m) $messages.Add($m) }

            $result | Should -Be $script:expectedWim
            Test-Path -LiteralPath $script:esd | Should -BeFalse
            Should -Invoke Invoke-WimUtilDismCommand -ModuleName 'WIMUtil.Core' -Times 2 -Exactly -ParameterFilter { $Arguments -match '/Export-Image' }
            Should -Invoke Invoke-WimUtilDismCommand -ModuleName 'WIMUtil.Core' -Times 1 -Exactly -ParameterFilter { $Arguments -match '/SourceIndex:1 ' }
            Should -Invoke Invoke-WimUtilDismCommand -ModuleName 'WIMUtil.Core' -Times 1 -Exactly -ParameterFilter { $Arguments -match '/SourceIndex:2 ' }
            $messages.Count | Should -Be 2
        }

        It 'throws and keeps the ESD when DISM fails' {
            $script:dismExitCode = 1
            { Convert-WimUtilEsdToWim -ImageFile $script:esd } | Should -Throw '*ESD-to-WIM conversion failed*'
            Test-Path -LiteralPath $script:esd | Should -BeTrue
        }
    }
}

Describe 'WIM mount and driver operations' {
    BeforeEach {
        $script:dismExitCode = 0
        $script:dismArguments = New-Object System.Collections.Generic.List[string]
        Mock Invoke-WimUtilDismCommand -ModuleName 'WIMUtil.Core' {
            $script:dismArguments.Add($Arguments)
            return $script:dismExitCode
        }
        $script:wim = Join-Path $TestDrive ("install-" + [guid]::NewGuid().ToString('N') + '.wim')
        Set-Content -Path $script:wim -Value 'fake'
        $script:mountDir = Join-Path $TestDrive ("mount-" + [guid]::NewGuid().ToString('N'))
    }

    It 'mounts an image with the requested index' {
        Mount-WimUtilImage -WimFile $script:wim -MountDir $script:mountDir -Index 3
        Test-Path -LiteralPath $script:mountDir | Should -BeTrue
        $script:dismArguments[0] | Should -Match '/Mount-Wim'
        $script:dismArguments[0] | Should -Match '/Index:3'
    }

    It 'refuses to mount over a non-empty mount directory' {
        New-Item -ItemType Directory -Path $script:mountDir -Force | Out-Null
        Set-Content -Path (Join-Path $script:mountDir 'busy.txt') -Value 'x'
        { Mount-WimUtilImage -WimFile $script:wim -MountDir $script:mountDir } | Should -Throw '*Mount directory is not empty*'
    }

    It 'throws when DISM mount fails' {
        $script:dismExitCode = 1
        { Mount-WimUtilImage -WimFile $script:wim -MountDir $script:mountDir } | Should -Throw '*WIM mounting failed*'
    }

    It 'adds drivers to a mounted image' {
        New-Item -ItemType Directory -Path $script:mountDir -Force | Out-Null
        $drivers = Join-Path $TestDrive 'driver-folder'
        New-Item -ItemType Directory -Path $drivers -Force | Out-Null
        Add-WimUtilDriversToImage -DriversDir $drivers -MountDir $script:mountDir
        $script:dismArguments[0] | Should -Match '/Image:'
        $script:dismArguments[0] | Should -Match '/Add-Driver'
        $script:dismArguments[0] | Should -Match '/Recurse'
    }

    It 'throws when DISM add-driver fails' {
        New-Item -ItemType Directory -Path $script:mountDir -Force | Out-Null
        $drivers = Join-Path $TestDrive 'driver-folder-fail'
        New-Item -ItemType Directory -Path $drivers -Force | Out-Null
        $script:dismExitCode = 1
        { Add-WimUtilDriversToImage -DriversDir $drivers -MountDir $script:mountDir } | Should -Throw '*Adding drivers to the image failed*'
    }

    It 'commits or discards the mounted image' {
        Unmount-WimUtilImage -MountDir $script:mountDir | Should -BeTrue
        $script:dismArguments[0] | Should -Match '/Unmount-Wim'
        $script:dismArguments[0] | Should -Match '/Commit'

        Unmount-WimUtilImage -MountDir $script:mountDir -Discard | Should -BeTrue
        $script:dismArguments[1] | Should -Match '/Discard'

        $script:dismExitCode = 1
        Unmount-WimUtilImage -MountDir $script:mountDir | Should -BeFalse
    }
}

Describe 'Invoke-WimUtilInstallImageInjection' {
    BeforeEach {
        $script:work = Join-Path $TestDrive ("work-" + [guid]::NewGuid().ToString('N'))
        $script:sources = Join-Path $script:work 'sources'
        New-Item -ItemType Directory -Path $script:sources -Force | Out-Null
        Set-Content -Path (Join-Path $script:sources 'install.wim') -Value 'fake'

        $script:drivers = Join-Path $script:work 'drivers'
        New-Item -ItemType Directory -Path $script:drivers -Force | Out-Null
        Set-Content -Path (Join-Path $script:drivers 'test.inf') -Value '[Version]'

        $script:dismExitCode = 0
        $script:failAddDriver = $false
        Mock Invoke-WimUtilDismCommand -ModuleName 'WIMUtil.Core' {
            if ($script:failAddDriver -and $Arguments -match '/Add-Driver') { return 1 }
            return $script:dismExitCode
        }
        Mock Get-WimUtilWimImageIndexes -ModuleName 'WIMUtil.Core' { return @(1, 2) }
    }

    It 'mounts, injects, and commits every image index' {
        $messages = New-Object System.Collections.Generic.List[string]
        $count = Invoke-WimUtilInstallImageInjection -WorkingDirectory $script:work -DriversDir $script:drivers -OnStatus { param($m) $messages.Add($m) }

        $count | Should -Be 2
        Should -Invoke Invoke-WimUtilDismCommand -ModuleName 'WIMUtil.Core' -Times 2 -Exactly -ParameterFilter { $Arguments -match '/Mount-Wim' }
        Should -Invoke Invoke-WimUtilDismCommand -ModuleName 'WIMUtil.Core' -Times 2 -Exactly -ParameterFilter { $Arguments -match '/Mount-Wim' -and $Arguments -match 'WIMUtil\\Mount_' }
        Should -Invoke Invoke-WimUtilDismCommand -ModuleName 'WIMUtil.Core' -Times 2 -Exactly -ParameterFilter { $Arguments -match '/Add-Driver' }
        Should -Invoke Invoke-WimUtilDismCommand -ModuleName 'WIMUtil.Core' -Times 2 -Exactly -ParameterFilter { $Arguments -match '/Unmount-Wim' -and $Arguments -match '/Commit' }
        $messages.Count | Should -Be 2
    }

    It 'discards the mounted image and throws when adding drivers fails' {
        $script:failAddDriver = $true
        { Invoke-WimUtilInstallImageInjection -WorkingDirectory $script:work -DriversDir $script:drivers } | Should -Throw '*Error injecting drivers into image index 1*'
        Should -Invoke Invoke-WimUtilDismCommand -ModuleName 'WIMUtil.Core' -Times 1 -Exactly -ParameterFilter { $Arguments -match '/Discard' }
        Should -Invoke Invoke-WimUtilDismCommand -ModuleName 'WIMUtil.Core' -Times 0 -Exactly -ParameterFilter { $Arguments -match '/Commit' }
    }

    It 'converts an ESD image before injecting' {
        Remove-Item -LiteralPath (Join-Path $script:sources 'install.wim') -Force
        $esd = Join-Path $script:sources 'install.esd'
        $wim = Join-Path $script:sources 'install.wim'
        Set-Content -Path $esd -Value 'fake-esd'

        Mock Convert-WimUtilEsdToWim -ModuleName 'WIMUtil.Core' {
            Set-Content -Path $wim -Value 'fake-wim'
            Remove-Item -LiteralPath $esd -Force
            return $wim
        }

        $count = Invoke-WimUtilInstallImageInjection -WorkingDirectory $script:work -DriversDir $script:drivers
        $count | Should -Be 2
        Should -Invoke Convert-WimUtilEsdToWim -ModuleName 'WIMUtil.Core' -Times 1 -Exactly
        Should -Invoke Invoke-WimUtilDismCommand -ModuleName 'WIMUtil.Core' -Times 2 -Exactly -ParameterFilter { $Arguments -match '/Mount-Wim' }
    }

    It 'throws when the working directory is missing' {
        { Invoke-WimUtilInstallImageInjection -WorkingDirectory (Join-Path $TestDrive 'missing-work') -DriversDir $script:drivers } | Should -Throw '*Working directory is not set*'
    }

    It 'throws when the drivers folder is missing' {
        { Invoke-WimUtilInstallImageInjection -WorkingDirectory $script:work -DriversDir (Join-Path $TestDrive 'missing-drivers') } | Should -Throw '*Drivers folder not found*'
    }

    It 'throws when the install image is missing' {
        Remove-Item -LiteralPath (Join-Path $script:sources 'install.wim') -Force
        { Invoke-WimUtilInstallImageInjection -WorkingDirectory $script:work -DriversDir $script:drivers } | Should -Throw '*No install.wim or install.esd*'
    }
}

Describe 'Get-WimUtilOscdimgPath' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ("osc-" + [guid]::NewGuid().ToString('N'))
        $script:bundled = Join-Path $script:root 'assets\executables\oscdimg.exe'
        New-Item -ItemType Directory -Path (Split-Path -Parent $script:bundled) -Force | Out-Null
        Set-Content -Path $script:bundled -Value 'bundled-exe'
        $script:expectedHash = Get-WimUtilFileSha256 -Path $script:bundled

        $script:cache = Join-Path $script:root 'cache\oscdimg.exe'
        New-Item -ItemType Directory -Path (Split-Path -Parent $script:cache) -Force | Out-Null
        Set-Content -Path $script:cache -Value 'cached-exe'

        $script:adk = Join-Path $script:root 'adk\oscdimg.exe'
        New-Item -ItemType Directory -Path (Split-Path -Parent $script:adk) -Force | Out-Null
        Set-Content -Path $script:adk -Value 'adk-exe'
    }

    It 'prefers the hash-verified bundled copy' {
        Get-WimUtilOscdimgPath -AppRoot $script:root -CachePath $script:cache -AdkPath $script:adk -ExpectedHash $script:expectedHash | Should -Be $script:bundled
    }

    It 'skips a bundled copy with the wrong hash and uses the matching cache' {
        Set-Content -Path $script:cache -Value 'cached-match'
        $cacheHash = Get-WimUtilFileSha256 -Path $script:cache
        Get-WimUtilOscdimgPath -AppRoot $script:root -CachePath $script:cache -AdkPath $script:adk -ExpectedHash $cacheHash | Should -Be $script:cache
    }

    It 'falls back to the installed ADK copy when bundle and cache are unavailable' {
        Remove-Item -LiteralPath $script:bundled -Force
        Remove-Item -LiteralPath $script:cache -Force
        Get-WimUtilOscdimgPath -AppRoot $script:root -CachePath $script:cache -AdkPath $script:adk -ExpectedHash $script:expectedHash | Should -Be $script:adk
    }

    It 'returns null when no copy is available' {
        Remove-Item -LiteralPath $script:bundled -Force
        Remove-Item -LiteralPath $script:cache -Force
        Remove-Item -LiteralPath $script:adk -Force
        Get-WimUtilOscdimgPath -AppRoot $script:root -CachePath $script:cache -AdkPath $script:adk -ExpectedHash $script:expectedHash | Should -BeNullOrEmpty
    }

    It 'builds a per-user cache path under WIMUtil' {
        $cachePath = Get-WimUtilOscdimgCachePath
        $cachePath | Should -Match 'WIMUtil\\oscdimg\.exe$'
    }
}

Describe 'Get-WimUtilOscdimgArguments' {
    It 'builds dual BIOS/UEFI boot arguments' {
        $arguments = Get-WimUtilOscdimgArguments -SourceDir 'C:\Media' -IsoPath 'C:\Out\new.iso'
        $arguments | Should -Be '-m -o -u2 -udfver102 -bootdata:2#p0,e,b"C:\Media\boot\etfsboot.com"#pEF,e,b"C:\Media\efi\microsoft\boot\efisys.bin" "C:\Media" "C:\Out\new.iso"'
    }
}