#Requires -Version 5.1
<#
.SYNOPSIS
  Rebuild Chrome, strip it, and install Chrome plus helpers onto the local ChromiumOS disk.

.DESCRIPTION
  Compiles the local nvidia-generic Chrome tree, strips the binary, then mounts
  only the disk whose serial is recorded in safety/machine.local.conf. The
  installer refuses Windows boot/system disks and any serial listed as protected
  on this machine.

.EXAMPLE
  .\tools\rebuild-and-install.cmd
#>
[CmdletBinding()]
param()

$ErrorActionPreference = "Stop"
$Repo = Split-Path -Parent $PSScriptRoot
$Installer = Join-Path $PSScriptRoot "install-nvidia.ps1"
$WslRepo = (& wsl.exe -d Ubuntu -- wslpath -a ($Repo -replace '\\', '/')).Trim()

Write-Host "Building Chrome for nvidia-generic"
& wsl.exe -d Ubuntu -- bash "$WslRepo/tools/compile-chrome-j4.sh"
if ($LASTEXITCODE -ne 0) { throw "Chrome build failed with exit $LASTEXITCODE" }

Write-Host "Stripping Chrome"
& wsl.exe -d Ubuntu -u root -- bash "$WslRepo/tools/strip-chrome.sh"
if ($LASTEXITCODE -ne 0) { throw "Chrome strip failed with exit $LASTEXITCODE" }

Write-Host "Installing Chrome and helpers onto the local ChromiumOS disk"
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $Installer -Chrome
if ($LASTEXITCODE -ne 0) { throw "Install failed with exit $LASTEXITCODE" }

Write-Host "Rebuild and install complete. Boot the ChromiumOS disk to use the new Chrome."
