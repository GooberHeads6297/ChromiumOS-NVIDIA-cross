#Requires -Version 5.1
<#
.SYNOPSIS
  Mount the ChromiumOS disk recorded in safety/machine.local.conf and install helpers.

.DESCRIPTION
  Matches the target disk by the serial in the local machine config, never by
  drive letter. Refuses Windows boot/system disks and any serial listed as
  protected on this machine. Elevates if needed.

.EXAMPLE
  .\tools\install-nvidia.ps1
  .\tools\install-nvidia.ps1 -Chrome
#>
[CmdletBinding()]
param(
    [switch]$Chrome
)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "machine-config.ps1")

$Repo = Get-RepoRootFromTools
$Job = Join-Path $PSScriptRoot "install-nvidia-job.sh"
$cfg = Read-MachineConfig
$TargetSerial = $cfg.TargetSerial
$Forbidden = $cfg.Forbidden

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($id)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not (Test-Admin)) {
    $args = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $PSCommandPath)
    if ($Chrome) { $args += "-Chrome" }
    $elevated = Start-Process -FilePath "powershell.exe" -Verb RunAs -ArgumentList $args -Wait -PassThru
    if (-not $elevated) { throw "Elevation cancelled" }
    exit $elevated.ExitCode
}

$matches = @(Get-Disk | Where-Object { (Normalize-Serial $_.SerialNumber) -eq $TargetSerial })
if ($matches.Count -ne 1) { throw "Expected one disk matching the local install target serial" }
$disk = $matches[0]
if ($Forbidden -contains (Normalize-Serial $disk.SerialNumber)) { throw "protected serial" }
if ($disk.IsBoot -or $disk.IsSystem) { throw "refusing system disk" }
foreach ($part in Get-Partition -DiskNumber $disk.Number -ErrorAction SilentlyContinue) {
    if ($part.DriveLetter -and ($cfg.ProtectedLetters -contains [string]$part.DriveLetter)) {
        throw "protected letter $($part.DriveLetter)"
    }
}

$physical = "\\.\PHYSICALDRIVE$($disk.Number)"
foreach ($part in Get-Partition -DiskNumber $disk.Number) {
    if ($part.DriveLetter) { cmd /c "mountvol $($part.DriveLetter): /P" | Out-Null }
}

Write-Host "Mounting $physical serial $($disk.SerialNumber)"
$mountOut = & wsl.exe --mount $physical --bare 2>&1 | Out-String
if ($LASTEXITCODE -ne 0) { throw "wsl --mount failed: $mountOut" }
Start-Sleep -Seconds 2

try {
    $unix = ([System.IO.File]::ReadAllText($Job) -replace "`r`n", "`n") -replace "`r", "`n"
    $tmp = Join-Path $env:TEMP "install-nvidia-job.sh"
    [System.IO.File]::WriteAllText($tmp, $unix)
    $chromeFlag = if ($Chrome) { "1" } else { "0" }
    $wslRepo = (& wsl.exe -d Ubuntu -- wslpath -a ($Repo -replace '\\', '/')).Trim()
    & wsl.exe -d Ubuntu -u root -- bash -lc "REPO_ROOT='$wslRepo' INSTALL_CHROME=$chromeFlag bash /mnt/c/Users/$env:USERNAME/AppData/Local/Temp/install-nvidia-job.sh"
    if ($LASTEXITCODE -ne 0) { throw "helper install failed with exit $LASTEXITCODE" }
} finally {
    & wsl.exe --unmount $physical | Out-Null
}

Write-Host "Installed helpers on the local ChromiumOS disk"
