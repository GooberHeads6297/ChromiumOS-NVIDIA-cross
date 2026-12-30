# Developer setup

This is the local workflow for an NVIDIA ChromiumOS machine with the supported
CPU and GPU. Read [SAFETY.md](../SAFETY.md) first.

## Disks

Match disks by serial. Never write by drive letter or disk number.

Record this machine's serials in `safety/machine.local.conf`. Copy
`safety/machine.local.conf.example` if that file does not exist yet. The local
file is not committed.

Ubuntu lives in WSL or on the host. The ChromiumOS checkout defaults to
`~/chromiumos`. This repository can live anywhere; the install scripts resolve
their own path.

## Daily Chrome rebuild

From Windows, in the repository root:

```powershell
.\tools\rebuild-and-install.cmd
```

That script builds the cached `out_cros_nvidia-generic/Release` tree, strips
Chrome, and installs Chrome plus helpers onto the serial in
`safety/machine.local.conf`.

If you only changed host scripts, skip the Chrome rebuild:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tools\install-nvidia.ps1
```

The installer elevates, mounts only the recorded ChromiumOS disk, writes ROOT-A
and the Steam container helpers, then unmounts.

## First boot after install

1. Boot ChromiumOS from the installed disk.
2. Sign in to the local account.
3. Use the launcher apps: Steam, Steam Files, Task Manager, Terminal,
   and Minecraft.

Terminal opens an `xterm` in the Steam Debian container. `apt` there installs
into that container. Minecraft is already in the container.

Task Manager lists Steam, Wine, Proton, and Minecraft on the **System**
and **All** tabs.

## Useful device commands

VT2 is Ctrl+Alt+F2. From crosh:

```bash
shell
sudo setup-steam-container steam
sudo setup-steam-container terminal
sudo setup-steam-container minecraft
sudo set-display-name "Your Name"
```

Logs persist under `/mnt/stateful_partition/unencrypted/nvidia-steam.log`.
