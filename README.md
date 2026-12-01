# Hyper-V Inventory

A single PowerShell script that inventories a Hyper-V host and writes the results to
CSV files, similar to what RVTools does for VMware.

The script runs **locally on the Hyper-V host** and only reads data: it does not change
any VM or host setting.

## Requirements

- Windows Server / Windows with the Hyper-V role installed
- Windows PowerShell 5.1 or PowerShell 7
- A PowerShell session **run as Administrator** (the script refuses to start otherwise)

## Usage

Copy `Get-HyperVInventory.ps1` to the host, open PowerShell as Administrator and run:

```powershell
.\Get-HyperVInventory.ps1
```

To choose the output folder:

```powershell
.\Get-HyperVInventory.ps1 -OutputPath D:\Inventory
```

If the execution policy blocks the script, allow it for the current session only:

```powershell
Set-ExecutionPolicy -Scope Process Bypass
```

### Parameters

| Parameter    | Default                                  | Description           |
|--------------|------------------------------------------|-----------------------|
| `OutputPath` | `.\HVInventory_<HOSTNAME>_<yyyyMMdd_HHmmss>` | Folder for the CSV files |

## Output

One comma-separated, UTF-8 CSV file per section. Empty sections are not written.

| File            | One row per        | Main columns |
|-----------------|--------------------|--------------|
| `Hosts.csv`     | host               | Manufacturer, model, serial, CPU (sockets/cores/logical), memory total/free, OS and build, last boot, VM count, assigned vCPUs, default VM/VHD paths, Live Migration, NUMA spanning |
| `VMs.csv`       | VM                 | State, heartbeat, uptime, guest OS and hostname, IPs, generation, config version, vCPU, memory (startup/assigned/dynamic min-max), disk count, provisioned/used GB, checkpoints, Secure Boot, Integration Services version, clustered, replication, auto start/stop, creation date, path, notes |
| `Disks.csv`     | virtual disk       | VM, controller, path, passthrough, format (VHD/VHDX), type (Fixed/Dynamic/Differencing), provisioned GB, file size GB, parent path |
| `NICs.csv`      | VM network adapter | VM, switch, MAC, dynamic MAC, IPs, VLAN mode and ID |
| `Snapshots.csv` | checkpoint         | VM, name, type, creation date, age in days, parent |
| `Switches.csv`  | virtual switch     | Type (External/Internal/Private), physical adapter, management OS, SET, bandwidth mode |
| `Volumes.csv`   | host volume        | Path (drive letter, mount point or CSV), label, file system, capacity, free GB and % |
| `Errors.csv`    | error              | Item that failed and the error message |

Every file includes a `Host` column, so the CSVs from several hosts can be merged.

## Clusters

The script only inventories the host it runs on. In a Failover Cluster, run it on
every node. Each node reports the VMs it currently owns, so there are no duplicates.

Example to merge the `VMs.csv` files from several nodes:

```powershell
Get-ChildItem .\HVInventory_*\VMs.csv |
    ForEach-Object { Import-Csv $_ } |
    Export-Csv .\All-VMs.csv -NoTypeInformation -Encoding UTF8
```

## Notes

- **Guest OS, hostname and IPs** come from Hyper-V Integration Services (KVP). They are
  empty for VMs that are powered off or have no Integration Services running.
- **VHD files that cannot be read** (missing file, no permissions) are still listed in
  `Disks.csv` with empty size columns, and the error is recorded in `Errors.csv`.
- **Passthrough disks** have no VHD file, so their format and size are empty.
- **VLAN ID** is only filled for adapters in Access mode. For Trunk or Private mode see
  the `VlanMode` column.
- If one VM fails, the error goes to `Errors.csv` and the script continues with the
  next VM.
