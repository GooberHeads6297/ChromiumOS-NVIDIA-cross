# Setup for a matching CPU and GPU

This board is built for:

- AMD Ryzen 9 7900X with Raphael integrated graphics
- NVIDIA GeForce RTX 4070 Ti SUPER (`10de:2705`)

Keep a monitor on the motherboard video output. That iGPU path is the recovery
console if the RTX modeset fails.

Read [SAFETY.md](../SAFETY.md) first. Match disks by serial. Never write by drive
letter or disk number.

## 1. Check the hardware

From Ubuntu:

```bash
./tools/check-supported-hardware.sh
lspci -nn | grep -E 'VGA|3D|Display'
nvidia-smi
```

## 2. Record this machine's disks

```bash
cp safety/machine.local.conf.example safety/machine.local.conf
lsblk -o NAME,SIZE,MODEL,SERIAL,TYPE
```

On Windows:

```powershell
Get-Disk | Select-Object Number, FriendlyName, SerialNumber, IsBoot, IsSystem
```

Put the ChromiumOS disk serial in `INSTALL_TARGET_SERIAL`. Put the Windows or
Ubuntu system disks in `FORBIDDEN_DISK_SERIALS`. `safety/machine.local.conf` stays
on this machine and is not committed.

## 3. Build

```bash
./sdk/bootstrap.sh --check
./sdk/bootstrap.sh
./tools/fetch-nvidia.sh
./tools/fetch-amdgpu-firmware.sh
./sdk/build.sh --board nvidia-generic all
```

The first sync and board build take many hours. Run `cros_sdk` as your user, not
as root.

## 4. Install

Flash a USB stick, boot it, then install to the recorded ChromiumOS disk:

```bash
sudo install-to-disk.sh --dst /dev/DISK --serial YOUR_DISK_SERIAL --dry-run
sudo install-to-disk.sh --dst /dev/DISK --serial YOUR_DISK_SERIAL
```

The full runbook is [INSTALL.md](INSTALL.md).

On a Windows host with WSL, daily Chrome rebuilds use:

```powershell
.\tools\rebuild-and-install.cmd
```

That script builds Chrome, strips it, and installs onto the serial in
`safety/machine.local.conf`.

## 5. First boot

1. Boot the ChromiumOS disk.
2. Create the local account at **http://127.0.0.1:17891/**.
3. Open Steam, Steam Files, Task Manager, Terminal, or Minecraft from the launcher.

Useful logs:

- `/mnt/stateful_partition/unencrypted/nvidia-steam.log`
- `/mnt/stateful_partition/unencrypted/nvidia-gui-bringup.log`

For a failed display bring-up, use [AUTO-DEBUG.md](AUTO-DEBUG.md). Collect
`nvidia-smi`, `lspci -nn`, and those logs. Do not include disk serials in a
public report.
