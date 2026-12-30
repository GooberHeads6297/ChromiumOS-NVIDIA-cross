# ChromiumOS on NVIDIA RTX

<p align="center">
  <strong>Steam, Minecraft, and Windows games on the ChromeOS desktop, rendered by the RTX.</strong>
</p>

<p align="center">
  Native NVIDIA driver support for ChromiumOS board <code>nvidia-generic</code>.
  Offline local accounts. No Google login. No FydeOS binaries.
</p>

Read [SAFETY.md](SAFETY.md) before flashing or installing. Match disks by serial.
The host system disk is never a flash or install target.

---

## What this actually is

This is ChromeOS running on the graphics card itself.

The RTX loads NVIDIA's open kernel modules. Ash, the ChromeOS desktop, scans out
through `nvidia-drm`. Steam, Minecraft, and Proton games run in a Debian container
that opens `/dev/nvidia*` directly and uses the matching NVIDIA userspace. Their
windows are translated onto the existing ChromeOS desktop through Xwayland and
Sommelier.

There is no Crostini VM and no virtio-gpu hop between the game and the GPU.
Display management stays with Ash. The game renders on the RTX, and the finished
frame is handed to the ChromeOS compositor.

---

## Showcase

These captures are from the live machine: RTX 4070 Ti SUPER, ChromeOS desktop,
Steam and Minecraft in ordinary Ash windows.

### Native Steam Rendering Through XWayland

<p align="center">
  <img src="docs/images/steam-native-xwayland.jpg" alt="Steam library and Task Manager on the ChromeOS desktop" width="920">
</p>

<p align="center"><em>Native Steam Rendering Through XWayland. The Steam client and Task Manager share the ChromeOS desktop.</em></p>

### Browse local files

<p align="center">
  <img src="docs/images/browse-local-files.png" alt="Steam Files browsing the Gray Zone Warfare install" width="920">
</p>

<p align="center"><em>Browse local files. Steam Files opens the Steam library from the Ash Files window.</em></p>

### GrayZone Warfare Run Through Midnight Sapphire (Jingle Shells Patch 0.5.3.0)

<p align="center">
  <img src="docs/images/gzw-midnight-sapphire-dusk.jpg" alt="Gray Zone Warfare at dusk with the ChromeOS launcher open" width="920">
</p>

<p align="center">
  <img src="docs/images/gzw-midnight-sapphire-day.jpg" alt="Gray Zone Warfare at Midnight Sapphire in daylight" width="920">
</p>

<p align="center"><em>GrayZone Warfare Run Through Midnight Sapphire (Jingle Shells Patch 0.5.3.0). The ChromeOS launcher stays available over the game.</em></p>

### Minecraft Java Edition (26.4.1)

<p align="center">
  <img src="docs/images/minecraft-launcher.jpg" alt="Minecraft Java Edition 26.4.1 launcher and local files" width="920">
</p>

<p align="center">
  <img src="docs/images/minecraft-java.jpg" alt="Minecraft Java Edition gameplay on ChromeOS" width="920">
</p>

<p align="center"><em>Minecraft Java Edition (26.4.1). The official launcher and the game run in the same native container as Steam.</em></p>

---

## RTX driver support

The board ships NVIDIA open kernel modules **595.91.07**, the matching userspace,
and Ada GSP firmware. Those three pieces have to stay on the same version or the
module refuses to load.

| Piece | Role |
| --- | --- |
| `nvidia`, `nvidia-drm`, `nvidia-modeset` | Kernel driver for the RTX 4070 Ti SUPER |
| `nvidia-drm.modeset=1` | Lets Ash and minigbm scan out on the RTX |
| NVIDIA EGL / Vulkan userspace | Chrome, Steam, and games talk to the real GPU |
| Raphael iGPU | Recovery console if the RTX path fails |

ChromeOS normally expects Mesa. This overlay points the display path at NVIDIA
instead: Ozone, minigbm, and the Steam container all use the RTX.

The kernel module, the libraries, and `gsp_ga10x.bin` are pinned together in
[`safety/limits.conf`](safety/limits.conf). A mismatch is a load failure, not a
hardware risk.

---

## How the driver is injected

The host owns the kernel driver. The Steam container does not load a second copy.
It receives the same device nodes and the same 595.91.07 userspace, then draws
into an Xwayland window that Sommelier places on the ChromeOS desktop.

```mermaid
flowchart TD
  rtx["RTX 4070 Ti SUPER"]
  mods["NVIDIA open modules 595.91.07"]
  drm["nvidia-drm modeset"]
  ash["ChromeOS Ash desktop"]
  nodes["/dev/nvidia* and /dev/dri"]
  libs["Matching NVIDIA userspace 595.91.07"]
  ctr["Debian Steam container"]
  apps["Steam, Proton, Minecraft"]
  xwl["Xwayland"]
  som["Sommelier"]

  rtx --> mods --> drm --> ash
  mods --> nodes
  libs --> ctr
  nodes --> ctr
  ctr --> apps --> xwl --> som --> ash
```

In practice that means:

1. The ChromiumOS kernel loads the NVIDIA modules and creates `/dev/nvidia*`.
2. The container rootfs already contains the matching NVIDIA libraries.
3. `setup-steam-container` bind-mounts the GPU nodes, CRAS audio sockets, and the
   Ash Wayland socket into that container.
4. Steam or Minecraft renders with native Vulkan or OpenGL on the RTX.
5. Xwayland and Sommelier translate the window onto the ChromeOS desktop.

Crostini is not in this path. Termina would put virtio-gpu between Proton and the
card, and that is the cost this design avoids.

---

## Set it up for yourself

This tree is aimed at a Ryzen 9 7900X with Raphael graphics and an RTX 4070 Ti
SUPER. The step-by-step guide is [docs/SETUP.md](docs/SETUP.md).

Do this from Ubuntu, as your user, not as root. `cros_sdk` refuses to run as root.
Keep a monitor on the motherboard iGPU for recovery.

### 1. Confirm the hardware and record your disks

```bash
./tools/check-supported-hardware.sh
cp safety/machine.local.conf.example safety/machine.local.conf
lsblk -o NAME,SIZE,MODEL,SERIAL,TYPE
```

Write your ChromiumOS disk serial into `safety/machine.local.conf`. That file
stays on your machine.

### 2. Prepare the host and build

```bash
./sdk/bootstrap.sh --check
./sdk/bootstrap.sh
./tools/fetch-nvidia.sh
./tools/fetch-amdgpu-firmware.sh
./sdk/build.sh --board nvidia-generic all
```

The first `repo sync` and board build take many hours.

### 3. Flash, boot, and install

```bash
./tools/flash.sh --board nvidia-generic --target usb --device /dev/sdX
```

Replace `/dev/sdX` with the USB stick you intend to write. Boot that stick, then
install to the disk whose serial you recorded. After the internal boot, create
the local account at **http://127.0.0.1:17891/**.

On Windows with WSL, later Chrome rebuilds use:

```powershell
.\tools\rebuild-and-install.cmd
```

That script builds Chrome, strips it, and installs onto the serial in
`safety/machine.local.conf`.

### 4. Use the desktop

1. Boot ChromiumOS from the installed disk.
2. Sign in to the local account.
3. Open Steam, Steam Files, Task Manager, Terminal, or Minecraft from the launcher.

On the device, VT2 is Ctrl+Alt+F2. From crosh:

```bash
shell
sudo setup-steam-container steam
sudo setup-steam-container terminal
sudo setup-steam-container minecraft
sudo set-display-name "Your Name"
```

---

## Where to go next

| Detail | Where |
| --- | --- |
| First-time setup for this CPU and GPU | [docs/SETUP.md](docs/SETUP.md) |
| Daily rebuild and install | [docs/DEVELOPER.md](docs/DEVELOPER.md) |
| Persistent GUI and local accounts | [docs/HABITABLE.md](docs/HABITABLE.md) |
| Full USB to NVMe to Steam runbook | [docs/INSTALL.md](docs/INSTALL.md) |
| Driver, display, and container design | [docs/architecture.md](docs/architecture.md) |
| Disk and GPU guardrails | [SAFETY.md](SAFETY.md) |
| Local accounts | [docs/LOCAL-ACCOUNTS.md](docs/LOCAL-ACCOUNTS.md) |
| Display bring-up notes | [docs/STAGE3-DISPLAY.md](docs/STAGE3-DISPLAY.md) |
| Trademark and third-party owners | [TRADEMARKS.md](TRADEMARKS.md) |
| License | [LICENSE](LICENSE) |
| Public upload checks | [docs/PUBLIC-UPLOAD.md](docs/PUBLIC-UPLOAD.md) |

## Supported hardware

- **RTX 4070 Ti SUPER** AD103 `10de:2705`, driver **595.91.07**
- Ryzen 9 7900X, Raphael iGPU `amdgpu`

Record your own disk serials locally. Debugging notes for this hardware class
are in [docs/hardware.md](docs/hardware.md).

## Trademarks

ChromiumOS, NVIDIA, GeForce, RTX, AMD, Ryzen, Steam, Proton, Minecraft, and
Gray Zone Warfare are trademarks of their respective owners. This project is
independent and is not endorsed by those owners. See [TRADEMARKS.md](TRADEMARKS.md).

## License

The source in this repository is under the BSD 3-Clause license in
[LICENSE](LICENSE). NVIDIA userspace, GSP firmware, and AMDGPU firmware are
fetched locally and are not redistributed here. Publish with git, and run
`./tools/check-public-upload.sh` first. See [docs/PUBLIC-UPLOAD.md](docs/PUBLIC-UPLOAD.md).
