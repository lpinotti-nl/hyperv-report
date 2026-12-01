#requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
<#
    Pester tests for Get-HyperVInventory.ps1

    Run:  Invoke-Pester -Path ./tests -Output Detailed
#>

BeforeAll {
    $script:ScriptPath = Join-Path $PSScriptRoot '../src/Get-HyperVInventory.ps1'
    $script:Content    = Get-Content -Path $ScriptPath -Raw
    $tokens = $null
    $script:ParseErrors = $null
    $script:Ast = [System.Management.Automation.Language.Parser]::ParseFile(
        (Resolve-Path $ScriptPath), [ref]$tokens, [ref]$script:ParseErrors)
}

Describe 'Static checks' {

    It 'parses without syntax errors' {
        $ParseErrors | Should -BeNullOrEmpty
    }

    It 'contains only ASCII characters (Windows PowerShell 5.1 safe)' {
        $Content -match '[^\x00-\x7F]' | Should -BeFalse
    }

    It 'requires to be run as Administrator' {
        $Content | Should -Match '(?m)^#requires -RunAsAdministrator'
    }

    It 'has comment-based help with synopsis and examples' {
        $help = $Ast.GetHelpContent()
        $help.Synopsis | Should -Not -BeNullOrEmpty
        $help.Examples.Count | Should -BeGreaterThan 0
    }

    It 'declares the same version in $ScriptVersion, .NOTES and CHANGELOG.md' {
        $version = [regex]::Match($Content, "\`$ScriptVersion\s*=\s*'([^']+)'").Groups[1].Value
        $version | Should -Match '^\d+\.\d+\.\d+$'
        $Content | Should -Match "Version:\s*$([regex]::Escape($version))"

        $changelog = Get-Content (Join-Path $PSScriptRoot '../CHANGELOG.md') -Raw
        $latest = [regex]::Match($changelog, '## \[(\d+\.\d+\.\d+)\]').Groups[1].Value
        $latest | Should -Be $version
    }

    It 'is read-only (does not call cmdlets that change state)' {
        $ownFunctions = $Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true).Name
        $forbiddenVerbs = 'Set|Stop|Start|Restart|Remove|Checkpoint|Restore|Suspend|Resume|Move|Update|Enable|Disable|Rename|Mount|Dismount|Optimize|Resize|Merge|Repair|Add'
        $commands = $Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.CommandAst] }, $true) |
            ForEach-Object { $_.GetCommandName() } |
            Where-Object { $_ -and $_ -notin $ownFunctions -and $_ -match "^($forbiddenVerbs)-" }
        $commands | Should -BeNullOrEmpty
    }
}

Describe 'Run against stubbed Hyper-V host' {

    BeforeAll {
        . (Join-Path $PSScriptRoot 'HyperVStubs.ps1')
        if (-not $env:COMPUTERNAME) { $env:COMPUTERNAME = 'HVTEST' }

        # The stubs replace the Hyper-V cmdlets, so elevation is not needed in tests
        $script:TestScript = Join-Path $TestDrive 'Get-HyperVInventory.ps1'
        ($Content -replace '(?m)^#requires -RunAsAdministrator\r?\n', '') | Set-Content -Path $TestScript

        # Run under a culture that uses ',' as decimal separator to prove the
        # output does not depend on the server language
        $previousCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
        [System.Threading.Thread]::CurrentThread.CurrentCulture = 'es-UY'

        $script:Out = Join-Path $TestDrive 'out'
        & $TestScript -OutputPath $Out 6>$null 3>$null

        $script:CultureAfterRun = [System.Threading.Thread]::CurrentThread.CurrentCulture.Name
        [System.Threading.Thread]::CurrentThread.CurrentCulture = $previousCulture

        $script:Csv = @{}
        foreach ($f in Get-ChildItem $Out -Filter *.csv) { $Csv[$f.BaseName] = @(Import-Csv $f.FullName) }
    }

    It 'writes the expected CSV files' {
        foreach ($name in 'RunInfo', 'Hosts', 'VMs', 'Disks', 'NICs', 'Snapshots', 'Switches', 'Volumes', 'Errors') {
            Join-Path $Out "$name.csv" | Should -Exist
        }
    }

    It 'packages all CSV files into a zip' {
        "$Out.zip" | Should -Exist
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = [System.IO.Compression.ZipFile]::OpenRead("$Out.zip")
        try { $zip.Entries.Count | Should -Be 9 } finally { $zip.Dispose() }
    }

    It 'uses comma as the delimiter' {
        (Get-Content (Join-Path $Out 'VMs.csv') -First 1) | Should -Match '^"Host","VM","State",'
    }

    It "writes en-US numbers ('.') and ISO 8601 dates regardless of culture" {
        ($Csv.VMs | Where-Object VM -eq 'web01').UptimeDays | Should -Be '3.5'
        ($Csv.Volumes | Where-Object Label -eq 'CSV1').FreePct | Should -Be '24.4'
        $Csv.VMs[0].Created | Should -Match '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$'
        $Csv.Hosts[0].LastBoot | Should -Match '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$'
    }

    It 'restores the original culture when it finishes' {
        $CultureAfterRun | Should -Be 'es-UY'
    }

    It 'records the script version in RunInfo.csv' {
        $Csv.RunInfo[0].ScriptVersion | Should -Match '^\d+\.\d+\.\d+$'
        $Csv.RunInfo[0].VMs | Should -Be 2
    }

    It 'collects host hardware' {
        $Csv.Hosts.Count | Should -Be 1
        $Csv.Hosts[0].CPUSockets | Should -Be 2
        $Csv.Hosts[0].CPUCores | Should -Be 64
        $Csv.Hosts[0].MemoryGB | Should -Be 256
    }

    It 'collects one row per VM with guest data from KVP' {
        $Csv.VMs.Count | Should -Be 2
        $web = $Csv.VMs | Where-Object VM -eq 'web01'
        $web.GuestOS | Should -Be 'Windows Server 2019 Standard'
        $web.GuestHostname | Should -Be 'web01.lab.local'
        $web.IPAddresses | Should -Be '10.0.20.15'
        $web.SecureBoot | Should -Be 'On'
        $web.Checkpoints | Should -Be 1
        $web.Notes | Should -Not -Match '\n'
    }

    It 'lists every disk, including unreadable and passthrough ones' {
        $Csv.Disks.Count | Should -Be 3
        ($Csv.Disks | Where-Object VM -eq 'db01').Passthrough | Should -Be 'True'
        ($Csv.Disks | Where-Object Path -like '*os.vhdx').ProvisionedGB | Should -Be 100
    }

    It 'leaves size columns empty for unreadable disks (not 0)' {
        $broken = $Csv.Disks | Where-Object Path -like '*broken.vhdx'
        $broken.ProvisionedGB | Should -BeNullOrEmpty
        $broken.FileSizeGB | Should -BeNullOrEmpty
    }

    It 'records unreadable disks in Errors.csv and keeps going' {
        $Csv.Errors.Count | Should -Be 1
        $Csv.Errors[0].Item | Should -BeLike '*broken.vhdx'
    }

    It 'collects NIC VLAN and checkpoints' {
        $Csv.NICs[0].VlanId | Should -Be 20
        $Csv.NICs[0].IPAddresses | Should -Be '10.0.20.15'
        $Csv.Snapshots[0].AgeDays | Should -BeGreaterOrEqual 30
    }

    It 'skips hidden system volumes' {
        $Csv.Volumes.Count | Should -Be 2
        $Csv.Volumes.Volume | Should -Not -Contain '\\?\Volume{abcd}\'
    }
}
