#requires -Version 5.1
#requires -RunAsAdministrator

<#
.SYNOPSIS
    Simple RVTools-style inventory of the local Hyper-V host. Writes one CSV per section.

.DESCRIPTION
    Run it directly on the Hyper-V host. It collects:
      Hosts.csv      Host hardware, OS and Hyper-V settings
      VMs.csv        One row per VM (state, CPU, memory, guest OS, IPs, disks, checkpoints...)
      Disks.csv      Virtual disks (VHD/VHDX) attached to each VM
      NICs.csv       VM network adapters (switch, MAC, IPs, VLAN)
      Snapshots.csv  Checkpoints and their age
      Switches.csv   Virtual switches
      Volumes.csv    Host volumes (local disks and CSVs) with free space
      RunInfo.csv    Script version, who ran it, when, duration and totals
      Errors.csv     Anything that failed during collection

    All CSV files are written to a folder and packaged into a zip with the same name,
    which is the single file to send back.

.PARAMETER OutputPath
    Output folder. Defaults to .\HVInventory_<hostname>_<date>.
    The zip is created next to it as <OutputPath>.zip.

.EXAMPLE
    .\Get-HyperVInventory.ps1

.EXAMPLE
    .\Get-HyperVInventory.ps1 -OutputPath D:\Inventory\HV01

.NOTES
    Version: 1.0.0
    Read-only: the script does not change any VM or host setting.
#>
param(
    [string]$OutputPath = ".\HVInventory_$($env:COMPUTERNAME)_$(Get-Date -Format yyyyMMdd_HHmmss)"
)

$ErrorActionPreference = 'Stop'
$ScriptVersion = '1.0.0'
$startTime = Get-Date

# Use the en-US culture regardless of the server language ('.' as decimal separator),
# so the comma-separated files are the same on every host
$originalCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
[System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::GetCultureInfo('en-US')
$hostName = $env:COMPUTERNAME

# One list per CSV file
$Hosts     = New-Object System.Collections.Generic.List[object]
$VMs       = New-Object System.Collections.Generic.List[object]
$Disks     = New-Object System.Collections.Generic.List[object]
$NICs      = New-Object System.Collections.Generic.List[object]
$Snapshots = New-Object System.Collections.Generic.List[object]
$Switches  = New-Object System.Collections.Generic.List[object]
$Volumes   = New-Object System.Collections.Generic.List[object]
$ErrorRows = New-Object System.Collections.Generic.List[object]

# ------------------------------------------------------------------------------------
# Helpers
# ------------------------------------------------------------------------------------

# Bytes -> GB, 2 decimals (empty when the size is unknown)
function ConvertTo-GB($Bytes) {
    if ($null -eq $Bytes) { return $null }
    [math]::Round($Bytes / 1GB, 2)
}

# Bytes -> MB, no decimals (empty when the size is unknown)
function ConvertTo-MB($Bytes) {
    if ($null -eq $Bytes) { return $null }
    [math]::Round($Bytes / 1MB, 0)
}

# Date -> ISO 8601 text, e.g. 2026-12-01 10:30:00 (empty when there is no date)
function Format-Date($Date) {
    if (-not $Date) { return $null }
    ([datetime]$Date).ToString('yyyy-MM-dd HH:mm:ss')
}

# Prints a warning and records the error for Errors.csv
function Add-Error($Item, $Message) {
    Write-Warning "$Item : $Message"
    $ErrorRows.Add([pscustomobject]@{ Host = $hostName; Item = $Item; Message = "$Message" })
}

# Reads the guest OS data that Integration Services publish (KVP) for every VM.
# Returns a hashtable: VMId -> @{ OSName = ...; FullyQualifiedDomainName = ...; ... }
function Get-GuestInfo {
    $result = @{}
    $kvps = Get-CimInstance -Namespace root/virtualization/v2 -ClassName Msvm_KvpExchangeComponent
    foreach ($kvp in $kvps) {
        $data = @{}
        foreach ($item in $kvp.GuestIntrinsicExchangeItems) {
            $xml   = [xml]$item
            $name  = ($xml.INSTANCE.PROPERTY | Where-Object NAME -eq 'Name').VALUE
            $value = ($xml.INSTANCE.PROPERTY | Where-Object NAME -eq 'Data').VALUE
            $data[$name] = $value
        }
        $result[$kvp.SystemName] = $data
    }
    return $result
}

Write-Host "Hyper-V Inventory v$ScriptVersion - collecting $hostName ..." -ForegroundColor Cyan

# ------------------------------------------------------------------------------------
# Host
# ------------------------------------------------------------------------------------
$vmHost = Get-VMHost
$cs     = Get-CimInstance -ClassName Win32_ComputerSystem
$os     = Get-CimInstance -ClassName Win32_OperatingSystem
$bios   = Get-CimInstance -ClassName Win32_BIOS
$cpus   = @(Get-CimInstance -ClassName Win32_Processor)
$vmList = @(Get-VM)

$Hosts.Add([pscustomobject]@{
    Host               = $hostName
    Domain             = $cs.Domain
    Manufacturer       = $cs.Manufacturer
    Model              = $cs.Model
    SerialNumber       = $bios.SerialNumber
    CPUModel           = $cpus[0].Name
    CPUSockets         = $cpus.Count
    CPUCores           = ($cpus | Measure-Object NumberOfCores -Sum).Sum
    LogicalProcessors  = $vmHost.LogicalProcessorCount
    MemoryGB           = ConvertTo-GB $cs.TotalPhysicalMemory
    MemoryFreeGB       = ConvertTo-GB ($os.FreePhysicalMemory * 1KB)
    OS                 = $os.Caption
    OSBuild            = $os.BuildNumber
    LastBoot           = Format-Date $os.LastBootUpTime
    VMCount            = $vmList.Count
    VMsRunning         = @($vmList | Where-Object State -eq 'Running').Count
    vCPUsAssigned      = ($vmList | Measure-Object ProcessorCount -Sum).Sum
    VirtualMachinePath = $vmHost.VirtualMachinePath
    VirtualDiskPath    = $vmHost.VirtualHardDiskPath
    LiveMigration      = $vmHost.VirtualMachineMigrationEnabled
    NumaSpanning       = $vmHost.NumaSpanningEnabled
})

# ------------------------------------------------------------------------------------
# Virtual switches
# ------------------------------------------------------------------------------------
foreach ($sw in Get-VMSwitch) {
    $Switches.Add([pscustomobject]@{
        Host              = $hostName
        Switch            = $sw.Name
        Type              = "$($sw.SwitchType)"
        PhysicalAdapter   = $sw.NetAdapterInterfaceDescription
        AllowManagementOS = $sw.AllowManagementOS
        SETEnabled        = $sw.EmbeddedTeamingEnabled
        BandwidthMode     = "$($sw.BandwidthReservationMode)"
    })
}

# ------------------------------------------------------------------------------------
# Volumes
# ------------------------------------------------------------------------------------
foreach ($vol in Get-CimInstance -ClassName Win32_Volume -Filter 'DriveType=3') {
    # Skip hidden system/recovery partitions (no drive letter or mount point)
    if (-not $vol.Capacity -or $vol.Name -like '\\?\*') { continue }

    $Volumes.Add([pscustomobject]@{
        Host       = $hostName
        Volume     = $vol.Name
        Label      = $vol.Label
        FileSystem = $vol.FileSystem
        CapacityGB = ConvertTo-GB $vol.Capacity
        FreeGB     = ConvertTo-GB $vol.FreeSpace
        FreePct    = [math]::Round(100 * $vol.FreeSpace / $vol.Capacity, 1)
    })
}

# ------------------------------------------------------------------------------------
# VMs
# ------------------------------------------------------------------------------------
$guestInfo = Get-GuestInfo

foreach ($vm in $vmList) {
    Write-Host "   $($vm.Name)"
    try {
        $guest = $guestInfo[$vm.VMId.Guid]
        if (-not $guest) { $guest = @{} }

        # Disks (passthrough disks have a DiskNumber and no VHD file)
        $vmDisks = @(Get-VMHardDiskDrive -VM $vm)
        $vmProvisioned = 0
        $vmUsed = 0
        foreach ($hd in $vmDisks) {
            $vhd = $null
            if ($hd.Path -and $null -eq $hd.DiskNumber) {
                try { $vhd = Get-VHD -Path $hd.Path }
                catch { Add-Error "$($vm.Name) disk $($hd.Path)" $_ }
            }
            $vmProvisioned += $vhd.Size
            $vmUsed        += $vhd.FileSize

            $Disks.Add([pscustomobject]@{
                Host          = $hostName
                VM            = $vm.Name
                Controller    = "$($hd.ControllerType) $($hd.ControllerNumber):$($hd.ControllerLocation)"
                Path          = $hd.Path
                Passthrough   = ($null -ne $hd.DiskNumber)
                Format        = "$($vhd.VhdFormat)"
                Type          = "$($vhd.VhdType)"
                ProvisionedGB = ConvertTo-GB $vhd.Size
                FileSizeGB    = ConvertTo-GB $vhd.FileSize
                ParentPath    = $vhd.ParentPath
            })
        }

        # Network adapters
        $vmIPs = @()
        foreach ($nic in Get-VMNetworkAdapter -VM $vm) {
            $vlan = Get-VMNetworkAdapterVlan -VMNetworkAdapter $nic
            $vmIPs += $nic.IPAddresses

            $NICs.Add([pscustomobject]@{
                Host        = $hostName
                VM          = $vm.Name
                Adapter     = $nic.Name
                Switch      = $nic.SwitchName
                MacAddress  = $nic.MacAddress
                DynamicMac  = $nic.DynamicMacAddressEnabled
                IPAddresses = (($nic.IPAddresses | Where-Object { $_ -notlike 'fe80*' }) -join ' ')
                VlanMode    = "$($vlan.OperationMode)"
                VlanId      = $vlan.AccessVlanId
            })
        }

        # Checkpoints
        $vmSnapshots = @(Get-VMSnapshot -VM $vm)
        foreach ($snap in $vmSnapshots) {
            $Snapshots.Add([pscustomobject]@{
                Host       = $hostName
                VM         = $vm.Name
                Checkpoint = $snap.Name
                Type       = "$($snap.SnapshotType)"
                Created    = Format-Date $snap.CreationTime
                AgeDays    = [math]::Round(((Get-Date) - $snap.CreationTime).TotalDays, 1)
                Parent     = $snap.ParentSnapshotName
            })
        }

        # Secure Boot only exists on Generation 2 VMs
        $secureBoot = ''
        if ($vm.Generation -eq 2) { $secureBoot = "$((Get-VMFirmware -VM $vm).SecureBoot)" }

        # VM summary row
        $VMs.Add([pscustomobject]@{
            Host                = $hostName
            VM                  = $vm.Name
            State               = "$($vm.State)"
            Heartbeat           = "$($vm.Heartbeat)"
            UptimeDays          = [math]::Round($vm.Uptime.TotalDays, 1)
            GuestOS             = $guest['OSName']
            GuestHostname       = $guest['FullyQualifiedDomainName']
            IPAddresses         = (($vmIPs | Where-Object { $_ -notlike 'fe80*' }) -join ' ')
            Generation          = $vm.Generation
            ConfigVersion       = $vm.Version
            vCPU                = $vm.ProcessorCount
            MemoryStartupMB     = ConvertTo-MB $vm.MemoryStartup
            MemoryAssignedMB    = ConvertTo-MB $vm.MemoryAssigned
            DynamicMemory       = $vm.DynamicMemoryEnabled
            MemoryMinMB         = ConvertTo-MB $vm.MemoryMinimum
            MemoryMaxMB         = ConvertTo-MB $vm.MemoryMaximum
            Disks               = $vmDisks.Count
            ProvisionedGB       = ConvertTo-GB $vmProvisioned
            UsedGB              = ConvertTo-GB $vmUsed
            Checkpoints         = $vmSnapshots.Count
            SecureBoot          = $secureBoot
            IntegrationServices = $vm.IntegrationServicesVersion
            IsClustered         = $vm.IsClustered
            Replication         = "$($vm.ReplicationState)"
            AutoStartAction     = "$($vm.AutomaticStartAction)"
            AutoStopAction      = "$($vm.AutomaticStopAction)"
            Created             = Format-Date $vm.CreationTime
            Path                = $vm.Path
            Notes               = ($vm.Notes -replace "\r?\n", ' ')
        })
    } catch {
        Add-Error $vm.Name $_
    }
}

# ------------------------------------------------------------------------------------
# Export to CSV (comma separated, UTF-8)
# ------------------------------------------------------------------------------------
New-Item -ItemType Directory -Path $OutputPath -Force | Out-Null

# Run metadata, so whoever receives the files knows how and when they were produced
$RunInfo = [pscustomobject]@{
    ScriptVersion     = $ScriptVersion
    Host              = $hostName
    RunBy             = "$env:USERDOMAIN\$env:USERNAME"
    StartTime         = Format-Date $startTime
    DurationSec       = [math]::Round(((Get-Date) - $startTime).TotalSeconds, 0)
    PowerShellVersion = $PSVersionTable.PSVersion.ToString()
    VMs               = $VMs.Count
    Disks             = $Disks.Count
    NICs              = $NICs.Count
    Snapshots         = $Snapshots.Count
    Errors            = $ErrorRows.Count
}

$output = [ordered]@{
    RunInfo   = @($RunInfo)
    Hosts     = $Hosts
    VMs       = $VMs
    Disks     = $Disks
    NICs      = $NICs
    Snapshots = $Snapshots
    Switches  = $Switches
    Volumes   = $Volumes
    Errors    = $ErrorRows
}

foreach ($name in $output.Keys) {
    $rows = $output[$name]
    if ($rows.Count -eq 0) { continue }
    $file = Join-Path $OutputPath "$name.csv"
    $rows | Export-Csv -Path $file -NoTypeInformation -Encoding UTF8 -Delimiter ','
    Write-Host ("{0,-10} {1,5} rows -> {2}" -f $name, $rows.Count, $file)
}

# Package everything into a single zip to send back
$zipPath = "$($OutputPath.TrimEnd('\', '/')).zip"
Compress-Archive -Path (Join-Path $OutputPath '*.csv') -DestinationPath $zipPath -Force

Write-Host "Done. $($VMs.Count) VMs, $($ErrorRows.Count) errors." -ForegroundColor Green
Write-Host "Send this file: $zipPath" -ForegroundColor Green

[System.Threading.Thread]::CurrentThread.CurrentCulture = $originalCulture
