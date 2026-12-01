#requires -Version 5.1
<#
.SYNOPSIS
    Validates Get-HyperVInventory.ps1 and builds a versioned release package.

.DESCRIPTION
    1. Lint:    PSScriptAnalyzer over src/ (fails on Error severity).
    2. Test:    Pester tests in tests/ (fails on any failed test).
    3. Package: dist/HyperVInventory-<version>.zip with the script, README and CHANGELOG,
                plus a .sha256 file with the zip checksum.

    The version is read from $ScriptVersion in the script.

.PARAMETER SkipTests
    Skip lint and tests (not recommended for releases).

.PARAMETER CertificateThumbprint
    Optional. Thumbprint of a code signing certificate in Cert:\CurrentUser\My.
    When given, the packaged script is Authenticode-signed (Windows only).

.EXAMPLE
    ./build.ps1

.EXAMPLE
    ./build.ps1 -CertificateThumbprint 0123456789ABCDEF0123456789ABCDEF01234567
#>
[CmdletBinding()]
param(
    [switch]$SkipTests,
    [string]$CertificateThumbprint
)

$ErrorActionPreference = 'Stop'

$root      = $PSScriptRoot
$source    = Join-Path $root 'src/Get-HyperVInventory.ps1'
$version   = [regex]::Match((Get-Content $source -Raw), "\`$ScriptVersion\s*=\s*'([^']+)'").Groups[1].Value
if (-not $version) { throw 'Could not read $ScriptVersion from src/Get-HyperVInventory.ps1' }

Write-Host "Building Hyper-V Inventory v$version" -ForegroundColor Cyan

# ------------------------------------------------------------------------------------
# 1. Lint and 2. Test
# ------------------------------------------------------------------------------------
if ($SkipTests) {
    Write-Warning 'Skipping lint and tests.'
} else {
    if (-not (Get-Module -ListAvailable -Name PSScriptAnalyzer)) {
        throw 'PSScriptAnalyzer is not installed: Install-Module PSScriptAnalyzer -Scope CurrentUser'
    }
    if (-not (Get-Module -ListAvailable -Name Pester | Where-Object Version -ge '5.0')) {
        throw 'Pester 5 is not installed: Install-Module Pester -MinimumVersion 5.0 -Scope CurrentUser -SkipPublisherCheck'
    }

    Write-Host '--> Lint (PSScriptAnalyzer)'
    $issues = Invoke-ScriptAnalyzer -Path (Join-Path $root 'src') -Recurse -Settings (Join-Path $root 'PSScriptAnalyzerSettings.psd1')
    if ($issues) { $issues | Format-Table Severity, Line, RuleName, Message -AutoSize -Wrap | Out-Host }
    if ($issues | Where-Object Severity -eq 'Error') { throw 'PSScriptAnalyzer reported errors.' }

    Write-Host '--> Tests (Pester)'
    $result = Invoke-Pester -Path (Join-Path $root 'tests') -Output Detailed -PassThru
    if ($result.FailedCount -gt 0) { throw "$($result.FailedCount) test(s) failed." }
}

# ------------------------------------------------------------------------------------
# 3. Package
# ------------------------------------------------------------------------------------
Write-Host '--> Package'
$name    = "HyperVInventory-$version"
$dist    = Join-Path $root 'dist'
$staging = Join-Path $dist $name
$zip     = Join-Path $dist "$name.zip"

if (Test-Path $staging) { Remove-Item $staging -Recurse -Force }
New-Item -ItemType Directory -Path $staging -Force | Out-Null

Copy-Item $source -Destination $staging
Copy-Item (Join-Path $root 'README.md'), (Join-Path $root 'CHANGELOG.md') -Destination $staging

if ($CertificateThumbprint) {
    $cert = Get-ChildItem "Cert:\CurrentUser\My\$CertificateThumbprint" -CodeSigningCert
    if (-not $cert) { throw "Code signing certificate $CertificateThumbprint not found in Cert:\CurrentUser\My" }
    $signature = Set-AuthenticodeSignature -FilePath (Join-Path $staging 'Get-HyperVInventory.ps1') `
        -Certificate $cert -TimestampServer 'http://timestamp.digicert.com'
    if ($signature.Status -ne 'Valid') { throw "Signing failed: $($signature.StatusMessage)" }
    Write-Host "    Signed by $($cert.Subject)"
}

Compress-Archive -Path (Join-Path $staging '*') -DestinationPath $zip -Force
$hash = (Get-FileHash -Path $zip -Algorithm SHA256).Hash
"$hash  $name.zip" | Set-Content -Path "$zip.sha256" -Encoding ascii

Write-Host ''
Write-Host "Release package : $zip" -ForegroundColor Green
Write-Host "SHA256          : $hash" -ForegroundColor Green
