# Hyper-V Inventory

Read-only inventory of a Hyper-V host, similar to what RVTools does for VMware.
It runs locally on the host and produces one zip with CSV files describing the host,
its VMs, disks, network adapters, checkpoints, virtual switches and volumes.

- **Read-only**: it does not change any VM or host setting.
- **No dependencies**: only the built-in Hyper-V and CIM cmdlets.
- **One file to send back**: all results are packaged into a single zip.

---

## For the person running the inventory

### Requirements

- Windows Server (or Windows) with the Hyper-V role
- Windows PowerShell 5.1 or PowerShell 7
- A PowerShell session **run as Administrator**

### 1. Verify and unpack the release

You receive `HyperVInventory-<version>.zip` and `HyperVInventory-<version>.zip.sha256`.
Check that the zip was not altered (the hash must match the content of the `.sha256` file):

```powershell
Get-FileHash .\HyperVInventory-1.0.0.zip -Algorithm SHA256
Get-Content  .\HyperVInventory-1.0.0.zip.sha256
```

Unpack it on the Hyper-V host and unblock the script (files downloaded from the
internet or copied from email are blocked by Windows):

```powershell
Expand-Archive .\HyperVInventory-1.0.0.zip -DestinationPath C:\Temp\HyperVInventory
Unblock-File C:\Temp\HyperVInventory\Get-HyperVInventory.ps1
```

### 2. Run it

Open PowerShell **as Administrator** on the host:

```powershell
cd C:\Temp\HyperVInventory
.\Get-HyperVInventory.ps1
```

If the execution policy blocks the script, allow it for the current session only:

```powershell
Set-ExecutionPolicy -Scope Process Bypass
```

To choose where the results go:

```powershell
.\Get-HyperVInventory.ps1 -OutputPath D:\Inventory\HV01
```

| Parameter    | Default                                      | Description |
|--------------|----------------------------------------------|-------------|
| `OutputPath` | `.\HVInventory_<HOSTNAME>_<yyyyMMdd_HHmmss>` | Folder for the CSV files. The zip is created next to it as `<OutputPath>.zip` |

Collection usually takes less than a minute. Large hosts with many VMs may take longer.

### 3. Send the results back

At the end the script prints the zip to send:

```
Done. 42 VMs, 0 errors.
Send this file: .\HVInventory_HV01_20261201_103000.zip
```

Send **only that zip**. If the summary shows errors, send it anyway: the errors are
included in `Errors.csv` and help diagnose the problem.

### Clusters

The script only inventories the host it runs on. In a Failover Cluster, run it on
**every node** and send one zip per node. Each node reports the VMs it currently
owns, so there are no duplicates.

---

## Output

One comma-separated, UTF-8 CSV per section, always in **en-US format** whatever the
server language: `.` as decimal separator and dates as `yyyy-MM-dd HH:mm:ss`.
Every file has a `Host` column, so files
from several hosts can be merged. Sections with no data (for example, no checkpoints)
are not written.

| File            | One row per        | Main columns |
|-----------------|--------------------|--------------|
| `RunInfo.csv`   | run                | Script version, host, user, start time, duration, totals |
| `Hosts.csv`     | host               | Manufacturer, model, serial, CPU (sockets/cores/logical), memory total/free, OS and build, last boot, VM count, assigned vCPUs, default VM/VHD paths, Live Migration, NUMA spanning |
| `VMs.csv`       | VM                 | State, heartbeat, uptime, guest OS and hostname, IPs, generation, config version, vCPU, memory (startup/assigned/dynamic min-max), disk count, provisioned/used GB, checkpoints, Secure Boot, Integration Services version, clustered, replication, auto start/stop, creation date, path, notes |
| `Disks.csv`     | virtual disk       | VM, controller, path, passthrough, format (VHD/VHDX), type (Fixed/Dynamic/Differencing), provisioned GB, file size GB, parent path |
| `NICs.csv`      | VM network adapter | VM, switch, MAC, dynamic MAC, IPs, VLAN mode and ID |
| `Snapshots.csv` | checkpoint         | VM, name, type, creation date, age in days, parent |
| `Switches.csv`  | virtual switch     | Type (External/Internal/Private), physical adapter, management OS, SET, bandwidth mode |
| `Volumes.csv`   | host volume        | Path (drive letter, mount point or CSV), label, file system, capacity, free GB and % |
| `Errors.csv`    | error              | Item that failed and the error message |

Merging the `VMs.csv` of several hosts:

```powershell
Get-ChildItem .\HVInventory_*\VMs.csv |
    ForEach-Object { Import-Csv $_ } |
    Export-Csv .\All-VMs.csv -NoTypeInformation -Encoding UTF8
```

### Notes on the data

- **Guest OS, hostname and IPs** come from Hyper-V Integration Services (KVP). They are
  empty for VMs that are powered off or have no Integration Services running.
- **Unreadable VHD files** (missing file, no permissions) are still listed in
  `Disks.csv` with empty size columns, and the error is recorded in `Errors.csv`.
- **Passthrough disks** have no VHD file, so their format and size are empty.
- **VLAN ID** is only filled for adapters in Access mode. For Trunk or Private mode see
  the `VlanMode` column.
- **Privacy**: the output contains host names, IP addresses and VM notes. Handle the
  zip as internal/confidential information.

---

## For maintainers

### Repository layout

```
src/Get-HyperVInventory.ps1     The script (the only file operators need)
tests/Get-HyperVInventory.Tests.ps1   Pester tests
tests/HyperVStubs.ps1           Fake Hyper-V/CIM cmdlets used by the tests
build.ps1                       Lint + tests + release package
PSScriptAnalyzerSettings.psd1   Lint rules
CHANGELOG.md                    Release history
```

### Development setup

```powershell
Install-Module Pester -MinimumVersion 5.0 -Scope CurrentUser -SkipPublisherCheck
Install-Module PSScriptAnalyzer -Scope CurrentUser
```

The tests replace the Hyper-V cmdlets with stubs, so they run on any OS with
PowerShell 7 (no Hyper-V or elevation needed):

```powershell
Invoke-Pester -Path ./tests -Output Detailed
```

They check that the script parses, is ASCII-only (Windows PowerShell 5.1 safe),
requires elevation, has help, keeps the version consistent, never calls state-changing
cmdlets, and produces the expected CSV files and zip from a fake host.

### Building a release

```powershell
./build.ps1
```

Produces in `dist/`:

```
HyperVInventory-<version>.zip          Script + README + CHANGELOG
HyperVInventory-<version>.zip.sha256   SHA256 checksum
```

To Authenticode-sign the script (Windows, code signing certificate in the user store):

```powershell
./build.ps1 -CertificateThumbprint <thumbprint>
```

A signed script runs under the `AllSigned` / `RemoteSigned` execution policies without
`Bypass`.

### Release process

1. Update the version (Semantic Versioning) in `src/Get-HyperVInventory.ps1`:
   `$ScriptVersion` and `Version:` in `.NOTES`.
2. Add a section for the new version at the top of `CHANGELOG.md`.
3. Run `./build.ps1` (tests check that the three versions match).
4. Commit, tag `v<version>` and publish a GitHub release with the zip and `.sha256`
   from `dist/`.
