<#
    Fake Hyper-V / CIM cmdlets used by the tests.

    They are defined as global functions, which take precedence over real cmdlets,
    so the inventory script can run on any machine (including non-Windows) and
    produce predictable output.

    Fake host "HVTEST" with:
      web01  Running, Gen 2, 2 disks (one unreadable), 1 NIC (VLAN 20), 1 checkpoint
      db01   Off,     Gen 1, 1 passthrough disk, no NICs
#>

$global:StubWebId = [guid]'11111111-1111-1111-1111-111111111111'
$global:StubDbId  = [guid]'22222222-2222-2222-2222-222222222222'

function global:New-KvpItem([string]$Name, [string]$Data) {
    "<INSTANCE CLASSNAME=`"Msvm_KvpExchangeDataItem`">" +
    "<PROPERTY NAME=`"Data`" TYPE=`"string`"><VALUE>$Data</VALUE></PROPERTY>" +
    "<PROPERTY NAME=`"Name`" TYPE=`"string`"><VALUE>$Name</VALUE></PROPERTY>" +
    "</INSTANCE>"
}

function global:Get-CimInstance {
    param([string]$ClassName, [string]$Namespace, [string]$Filter)
    switch ($ClassName) {
        'Win32_ComputerSystem' {
            [pscustomobject]@{ Name = 'HVTEST'; Domain = 'lab.local'; Manufacturer = 'Contoso'; Model = 'Server X1'; TotalPhysicalMemory = 256GB }
        }
        'Win32_OperatingSystem' {
            [pscustomobject]@{ Caption = 'Microsoft Windows Server 2022 Datacenter'; BuildNumber = '20348'; FreePhysicalMemory = 64GB / 1KB; LastBootUpTime = (Get-Date).AddDays(-10) }
        }
        'Win32_BIOS' {
            [pscustomobject]@{ SerialNumber = 'SN-12345' }
        }
        'Win32_Processor' {
            [pscustomobject]@{ Name = 'Intel Xeon Gold 6338'; NumberOfCores = 32 }
            [pscustomobject]@{ Name = 'Intel Xeon Gold 6338'; NumberOfCores = 32 }
        }
        'Win32_Volume' {
            [pscustomobject]@{ Name = 'C:\'; Label = 'OS'; FileSystem = 'NTFS'; Capacity = 200GB; FreeSpace = 100GB }
            [pscustomobject]@{ Name = 'C:\ClusterStorage\Volume1\'; Label = 'CSV1'; FileSystem = 'CSVFS'; Capacity = 2TB; FreeSpace = 500GB }
            [pscustomobject]@{ Name = '\\?\Volume{abcd}\'; Label = 'Recovery'; FileSystem = 'NTFS'; Capacity = 500MB; FreeSpace = 100MB }
        }
        'Msvm_KvpExchangeComponent' {
            [pscustomobject]@{
                SystemName = $global:StubWebId.Guid.ToUpper()
                GuestIntrinsicExchangeItems = @(
                    (New-KvpItem 'OSName' 'Windows Server 2019 Standard'),
                    (New-KvpItem 'FullyQualifiedDomainName' 'web01.lab.local')
                )
            }
        }
    }
}

function global:Get-VMHost {
    [pscustomobject]@{
        LogicalProcessorCount          = 128
        VirtualMachinePath             = 'C:\ClusterStorage\Volume1\VMs'
        VirtualHardDiskPath            = 'C:\ClusterStorage\Volume1\VMs'
        VirtualMachineMigrationEnabled = $true
        NumaSpanningEnabled            = $true
    }
}

function global:Get-VM {
    [pscustomobject]@{
        Name = 'web01'; VMId = $global:StubWebId; State = 'Running'; Heartbeat = 'OkApplicationsUnknown'
        Uptime = New-TimeSpan -Days 3 -Hours 12; Generation = 2; Version = '10.0'; ProcessorCount = 4
        MemoryStartup = 8GB; MemoryAssigned = 8GB; DynamicMemoryEnabled = $false; MemoryMinimum = 512MB; MemoryMaximum = 1TB
        IntegrationServicesVersion = '10.0.20348'; IsClustered = $true; ReplicationState = 'Disabled'
        AutomaticStartAction = 'StartIfRunning'; AutomaticStopAction = 'Save'; CreationTime = (Get-Date).AddYears(-1)
        Path = 'C:\ClusterStorage\Volume1\VMs\web01'; Notes = "Web server`r`nOwner: team A"
    }
    [pscustomobject]@{
        Name = 'db01'; VMId = $global:StubDbId; State = 'Off'; Heartbeat = ''
        Uptime = [timespan]::Zero; Generation = 1; Version = '9.0'; ProcessorCount = 8
        MemoryStartup = 16GB; MemoryAssigned = 0; DynamicMemoryEnabled = $true; MemoryMinimum = 4GB; MemoryMaximum = 32GB
        IntegrationServicesVersion = ''; IsClustered = $false; ReplicationState = 'Disabled'
        AutomaticStartAction = 'Nothing'; AutomaticStopAction = 'ShutDown'; CreationTime = (Get-Date).AddYears(-2)
        Path = 'D:\VMs\db01'; Notes = ''
    }
}

function global:Get-VMSwitch {
    [pscustomobject]@{ Name = 'vSwitch-Prod'; SwitchType = 'External'; NetAdapterInterfaceDescription = 'Mellanox ConnectX-5'; AllowManagementOS = $true; EmbeddedTeamingEnabled = $true; BandwidthReservationMode = 'Weight' }
}

function global:Get-VMHardDiskDrive {
    param($VM)
    switch ($VM.Name) {
        'web01' {
            [pscustomobject]@{ ControllerType = 'SCSI'; ControllerNumber = 0; ControllerLocation = 0; Path = 'C:\ClusterStorage\Volume1\VMs\web01\os.vhdx'; DiskNumber = $null }
            [pscustomobject]@{ ControllerType = 'SCSI'; ControllerNumber = 0; ControllerLocation = 1; Path = 'C:\ClusterStorage\Volume1\VMs\web01\broken.vhdx'; DiskNumber = $null }
        }
        'db01' {
            [pscustomobject]@{ ControllerType = 'IDE'; ControllerNumber = 0; ControllerLocation = 0; Path = 'Disk 3 2.00 TB Bus 0 Lun 3 Target 0'; DiskNumber = 3 }
        }
    }
}

function global:Get-VHD {
    param([string]$Path)
    if ($Path -like '*broken*') { throw "The system cannot find the file specified: $Path" }
    [pscustomobject]@{ VhdFormat = 'VHDX'; VhdType = 'Dynamic'; Size = 100GB; FileSize = 40GB; ParentPath = '' }
}

function global:Get-VMNetworkAdapter {
    param($VM)
    if ($VM.Name -eq 'web01') {
        [pscustomobject]@{ Name = 'Network Adapter'; SwitchName = 'vSwitch-Prod'; MacAddress = '00155D010203'; DynamicMacAddressEnabled = $true; IPAddresses = @('10.0.20.15', 'fe80::1') }
    }
}

function global:Get-VMNetworkAdapterVlan {
    param($VMNetworkAdapter)
    [pscustomobject]@{ OperationMode = 'Access'; AccessVlanId = 20 }
}

function global:Get-VMSnapshot {
    param($VM)
    if ($VM.Name -eq 'web01') {
        [pscustomobject]@{ Name = 'Before patching'; SnapshotType = 'Standard'; CreationTime = (Get-Date).AddDays(-30); ParentSnapshotName = '' }
    }
}

function global:Get-VMFirmware {
    param($VM)
    [pscustomobject]@{ SecureBoot = 'On' }
}
