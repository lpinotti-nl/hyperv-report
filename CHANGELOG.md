# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project follows [Semantic Versioning](https://semver.org/).

## [1.0.0] - 2026-12-01

### Added

- `Get-HyperVInventory.ps1`: read-only inventory of the local Hyper-V host.
- CSV output (comma separated, UTF-8): `Hosts`, `VMs`, `Disks`, `NICs`, `Snapshots`,
  `Switches`, `Volumes`, `Errors`.
- en-US output format on any server language: `.` decimal separator and
  `yyyy-MM-dd HH:mm:ss` dates.
- `RunInfo.csv` with script version, who ran it, start time, duration and totals.
- All CSV files packaged into a single zip to send back.
- Guest OS, hostname and IPs read from Integration Services (KVP).
- Per-VM error handling: a failing VM or unreadable VHD is logged to `Errors.csv`
  and collection continues.
- Pester tests with stubbed Hyper-V cmdlets, PSScriptAnalyzer settings and
  `build.ps1` to produce a versioned release zip with SHA256 checksum.
