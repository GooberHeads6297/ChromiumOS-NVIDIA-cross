#Requires -Version 5.1
<#
.SYNOPSIS
  Identify, dry-run, or write ChromiumOS onto the volume E disk.

.DESCRIPTION
  Matches the install target by the serial in safety/machine.local.conf, never
  by drive letter or disk number. Refuses Windows boot/system disks and any
  serial listed as protected on this machine. Default action is a read-only dry run.

  WSL cannot see this physical disk until it is attached. -Write mounts the
  matched disk into WSL, writes the built image, then detaches it.

.EXAMPLE
  .\tools\install-volume-e.ps1
  .\tools\install-volume-e.ps1 -Write
#>
[CmdletBinding()]
param(
    [switch]$Write,
    [string]$Image = "",
    [string]$Distro = "Ubuntu"
)

$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "machine-config.ps1")
$cfg = Read-MachineConfig
$TargetSerial = $cfg.TargetSerial
$ForbiddenSerials = $cfg.Forbidden
$TargetUniqueId = $cfg.TargetUniqueId
$TargetVolumeGuid = $cfg.TargetVolumeGuid

function Get-RepoRoot {
    return (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
}

function Find-DefaultImage {
    # `latest` is a Linux symlink. Windows often cannot follow it, so resolve
    # the real image path inside WSL first.
    try {
        $resolved = (& wsl.exe -d Ubuntu -- bash -lc 'readlink -f "${CROS_CHECKOUT:-$HOME/chromiumos}/src/build/images/nvidia-generic/latest/chromiumos_test_image.bin"' 2>$null)
        if ($resolved) {
            $resolved = $resolved.Trim()
            $win = (& wsl.exe -d Ubuntu -- wslpath -w $resolved 2>$null)
            if ($win -and (Test-Path -LiteralPath $win.Trim())) {
                return $win.Trim()
            }
        }
    } catch {
    }

    $wslHome = (& wsl.exe -d Ubuntu -- bash -lc 'printf %s "$HOME"').Trim()
    $roots = @(
        "\\wsl.localhost\Ubuntu$($wslHome -replace '/','\')\chromiumos\src\build\images\nvidia-generic",
        "\\wsl$\Ubuntu$($wslHome -replace '/','\')\chromiumos\src\build\images\nvidia-generic"
    )
    foreach ($root in $roots) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        $hits = Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending
        foreach ($dir in $hits) {
            $candidate = Join-Path $dir.FullName "chromiumos_test_image.bin"
            if (Test-Path -LiteralPath $candidate) { return $candidate }
        }
    }
    return $null
}

function Get-TargetDisk {
    $matches = @()
    foreach ($disk in Get-Disk) {
        $serial = Normalize-Serial $disk.SerialNumber
        if ($serial -eq $TargetSerial) {
            $matches += $disk
        }
    }
    if ($matches.Count -eq 0) {
        throw "No disk matching the local install target serial is present."
    }
    if ($matches.Count -gt 1) {
        throw "More than one disk matched the local install target serial; refusing to guess."
    }
    return $matches[0]
}

function Assert-SafeTarget($Disk) {
    $serial = Normalize-Serial $Disk.SerialNumber
    if ($ForbiddenSerials -contains $serial) {
        throw "Disk serial $($Disk.SerialNumber) is protected."
    }
    if ($Disk.IsBoot -or $Disk.IsSystem) {
        throw "Disk $($Disk.Number) is a Windows boot/system disk."
    }
    if ($TargetUniqueId -and $Disk.UniqueId -and ($Disk.UniqueId -ne $TargetUniqueId)) {
        throw "Disk unique id $($Disk.UniqueId) does not match the local target unique id."
    }

    $letters = @()
    foreach ($part in Get-Partition -DiskNumber $Disk.Number -ErrorAction SilentlyContinue) {
        if ($part.DriveLetter) { $letters += [string]$part.DriveLetter }
        if ($part.DriveLetter -and ($cfg.ProtectedLetters -contains [string]$part.DriveLetter)) {
            throw "Disk $($Disk.Number) currently hosts protected volume $($part.DriveLetter):."
        }
    }

    $ePart = Get-Partition -DriveLetter E -ErrorAction SilentlyContinue
    if ($ePart -and $ePart.DiskNumber -ne $Disk.Number) {
        Write-Warning "Volume E: is currently on disk $($ePart.DiskNumber), not the serial-matched disk $($Disk.Number)."
    }
    if ($letters -notcontains "E") {
        Write-Warning "Serial-matched disk $($Disk.Number) does not currently host E:. Serial remains the identity."
    }
}

function Show-Target($Disk, $ImagePath) {
    Write-Host ""
    Write-Host "=== volume E install target ==="
    Write-Host ("Disk number     : {0}" -f $Disk.Number)
    Write-Host ("Model           : {0}" -f $Disk.FriendlyName)
    Write-Host ("Serial          : {0}" -f $Disk.SerialNumber)
    Write-Host ("UniqueId        : {0}" -f $Disk.UniqueId)
    Write-Host ("Size bytes      : {0}" -f $Disk.Size)
    Write-Host ("Partition style : {0}" -f $Disk.PartitionStyle)
    Get-Partition -DiskNumber $Disk.Number | Format-Table PartitionNumber, DriveLetter, Size, Type -AutoSize | Out-String | Write-Host
    $vol = Get-Volume -DriveLetter E -ErrorAction SilentlyContinue
    if ($vol) {
        Write-Host ("E: label        : {0}" -f $vol.FileSystemLabel)
        Write-Host ("E: filesystem   : {0}" -f $vol.FileSystem)
        Write-Host ("E: unique id    : {0}" -f $vol.UniqueId)
        Write-Host ("E: free bytes   : {0}" -f $vol.SizeRemaining)
    }
    if ($ImagePath) {
        $item = Get-Item -LiteralPath $ImagePath
        Write-Host ("Image           : {0}" -f $item.FullName)
        Write-Host ("Image bytes     : {0}" -f $item.Length)
    } else {
        Write-Host "Image           : not built yet"
    }
}

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($id)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Restore-VolumeE {
    if (-not $TargetVolumeGuid) { return }
    $guid = "\\?\Volume{$TargetVolumeGuid}\"
    $mounted = Get-Volume -DriveLetter E -ErrorAction SilentlyContinue
    if ($mounted) { return }
    $stillThere = $false
    foreach ($line in (mountvol)) {
        if ($line -like "*$TargetVolumeGuid*") { $stillThere = $true }
    }
    if (-not $stillThere) { return }
    Write-Host "Restoring drive letter E: on the original NTFS volume"
    cmd /c "mountvol E: $guid" | Out-Null
}

$disk = Get-TargetDisk
Assert-SafeTarget $disk

if (-not $Image) {
    $Image = Find-DefaultImage
}

Show-Target $disk $Image

if (-not $Write) {
    Write-Host "Dry run: every identity check passed. Nothing was written."
    if (-not $Image) {
        Write-Host "Build the image first:  ./sdk/build.sh --board nvidia-generic all"
        exit 2
    }
    Write-Host ("WOULD write {0} to the local ChromiumOS disk" -f $Image)
    exit 0
}

if (-not $Image) {
    throw "No ChromiumOS image found. Build it before writing volume E."
}
if (-not (Test-Admin)) {
    Write-Host "Relaunching the write in an elevated PowerShell session."
    $argList = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Write -Distro `"$Distro`""
    if ($Image) {
        $argList += " -Image `"$Image`""
    }
    $elevated = Start-Process -FilePath "powershell.exe" -Verb RunAs -ArgumentList $argList -Wait -PassThru
    if (-not $elevated) {
        throw "Elevation was cancelled. Volume E was not written."
    }
    exit $elevated.ExitCode
}

$physical = "\\.\PHYSICALDRIVE$($disk.Number)"
Write-Host "Dismounting volumes on the serial-matched disk"
foreach ($part in Get-Partition -DiskNumber $disk.Number) {
    if ($part.DriveLetter) {
        $access = "$($part.DriveLetter):"
        cmd /c "mountvol $access /P" | Out-Null
    }
}

Write-Host "Attaching $physical to WSL as a bare disk"
& wsl.exe --mount $physical --bare
if ($LASTEXITCODE -ne 0) {
    Restore-VolumeE
    throw "wsl --mount failed for $physical"
}

$wslImage = (& wsl.exe -d Ubuntu -- bash -lc 'readlink -f "${CROS_CHECKOUT:-$HOME/chromiumos}/src/build/images/nvidia-generic/latest/chromiumos_test_image.bin"').Trim()
$wantSerial = $TargetSerial.ToLowerInvariant()
$writeScript = @'
set -euo pipefail
want="__TARGET_SERIAL__"
img="$1"
found=""
for d in /sys/block/*; do
  name=$(basename "$d")
  case "$name" in
    loop*|ram*|sr*) continue ;;
  esac
  serial=""
  if [ -r "$d/device/serial" ]; then
    serial=$(tr -cd '[:alnum:]' < "$d/device/serial" | tr '[:upper:]' '[:lower:]')
  fi
  if [ -z "$serial" ]; then
    serial=$(lsblk -dno SERIAL "/dev/$name" 2>/dev/null | tr -cd '[:alnum:]' | tr '[:upper:]' '[:lower:]' || true)
  fi
  if [ "$serial" = "$want" ]; then
    found="/dev/$name"
    break
  fi
done
[ -n "$found" ] || { echo "serial-matched disk not visible in WSL after mount" >&2; exit 1; }
echo "WSL device $found"
lsblk -o NAME,SIZE,MODEL,SERIAL "$found"
[ -f "$img" ] || { echo "missing image $img" >&2; exit 1; }
while read -r part mp; do
  [ -n "$mp" ] || continue
  echo "unmounting $part from $mp"
  sudo -n umount "$part" || umount "$part" || true
done < <(lsblk -lnpo NAME,MOUNTPOINT "$found" | awk 'NF==2 {print $1, $2}')
echo "Writing $img to $found"
if [ "$(id -u)" -eq 0 ]; then
  dd if="$img" of="$found" bs=4M status=progress conv=fsync
else
  sudo -n dd if="$img" of="$found" bs=4M status=progress conv=fsync
fi
sync
echo "dd finished"
'@
$writeScript = $writeScript.Replace("__TARGET_SERIAL__", $wantSerial)

$wrote = $false
try {
    $tmp = Join-Path $env:TEMP "cros-write-volume-e.sh"
    $unixScript = ($writeScript -replace "`r`n", "`n") -replace "`r", "`n"
    [System.IO.File]::WriteAllText($tmp, $unixScript)
    $wslTmp = (& wsl.exe -d $Distro -- wslpath -a ($tmp -replace "\\", "/")).Trim()
    if (-not $wslTmp) {
        throw "Could not convert the WSL write script path."
    }
    & wsl.exe -d $Distro -- bash "$wslTmp" "$wslImage"
    if ($LASTEXITCODE -ne 0) {
        throw "WSL image write failed"
    }
    $wrote = $true
} finally {
    & wsl.exe --unmount $physical | Out-Null
    if (-not $wrote) {
        Restore-VolumeE
    }
}

Write-Host "ChromiumOS image written to the local target disk"
Write-Host "Next: reboot and select that ChromiumOS disk in the firmware boot menu."
