#!/bin/bash
# Build the Debian Steam/X11 rootfs on the Ubuntu host.
# ChromeOS has no debootstrap, and Termina/Crostini is intentionally unused.
#
#   ./tools/build-steam-rootfs.sh
#
# Output:
#   $HOME/steam-container/rootfs
#   $HOME/steam-container/steam-rootfs.tar
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_ROOT="${STEAM_BUILD_ROOT:-${HOME}/steam-container}"
ROOTFS="${OUT_ROOT}/rootfs"
SUITE="${DEBIAN_SUITE:-bookworm}"
MIRROR="${DEBIAN_MIRROR:-https://deb.debian.org/debian}"
NVIDIA_VERSION="${NVIDIA_VERSION:-595.91.07}"
VENDOR="${REPO_ROOT}/vendor/NVIDIA-Linux-x86_64-${NVIDIA_VERSION}"
STEAM_TGZ_URL="${STEAM_TGZ_URL:-https://repo.steampowered.com/steam/archive/stable/steam_latest.tar.gz}"

log() { printf '[build-steam-rootfs] %s\n' "$*"; }
die() { printf '[build-steam-rootfs] ERROR %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "run as root: sudo $0"
command -v debootstrap >/dev/null || die "debootstrap missing"
[ -d "$VENDOR" ] || die "NVIDIA vendor bundle missing: $VENDOR"

mkdir -p "$OUT_ROOT"
if [ ! -x "${ROOTFS}/bin/bash" ]; then
  log "debootstrap ${SUITE} -> ${ROOTFS}"
  debootstrap --arch=amd64 --variant=minbase \
    --include=ca-certificates,curl,locales,gnupg \
    "$SUITE" "$ROOTFS" "$MIRROR"
else
  log "reusing existing rootfs at ${ROOTFS}"
fi

log "installing Steam, X11, and 32-bit userspace"
mountpoint -q "${ROOTFS}/proc" || mount -t proc proc "${ROOTFS}/proc"
mountpoint -q "${ROOTFS}/sys" || mount -t sysfs sys "${ROOTFS}/sys"
if ! mountpoint -q "${ROOTFS}/dev"; then
  mount --rbind /dev "${ROOTFS}/dev"
  mount --make-rslave "${ROOTFS}/dev"
fi
cp /etc/resolv.conf "${ROOTFS}/etc/resolv.conf"

cleanup_mounts() {
  if mountpoint -q "${ROOTFS}/dev"; then
    mount --make-rslave "${ROOTFS}/dev" 2>/dev/null || true
    umount -R "${ROOTFS}/dev" 2>/dev/null || umount -l "${ROOTFS}/dev" 2>/dev/null || true
  fi
  umount "${ROOTFS}/sys" 2>/dev/null || umount -l "${ROOTFS}/sys" 2>/dev/null || true
  umount "${ROOTFS}/proc" 2>/dev/null || umount -l "${ROOTFS}/proc" 2>/dev/null || true
}
trap cleanup_mounts EXIT

chroot "$ROOTFS" /bin/bash -euo pipefail <<'CHROOT'
export DEBIAN_FRONTEND=noninteractive
dpkg --add-architecture i386
apt-get update
apt-get install -y --no-install-recommends \
  ca-certificates curl locales dbus dbus-x11 \
  libc6:i386 libstdc++6:i386 libgcc-s1:i386 \
  libgl1:i386 libgl1 libegl1:i386 libegl1 libglx0:i386 libglx0 \
  libvulkan1:i386 libvulkan1 libdrm2:i386 libdrm2 \
  libx11-6:i386 libx11-6 libxext6:i386 libxext6 \
  libxrandr2:i386 libxrandr2 libxinerama1:i386 libxinerama1 \
  libxcursor1:i386 libxcursor1 libxi6:i386 libxi6 \
  libxfixes3:i386 libxfixes3 libxcb1:i386 libxcb1 \
  libasound2:i386 libasound2 libpulse0:i386 libpulse0 libopengl0 \
  libdbus-1-3:i386 libdbus-1-3 libnm0 \
  libnss3:i386 libnss3 libgtk-3-0:i386 libgtk-3-0 \
  libxss1:i386 libxss1 libgbm1 libglvnd0:i386 libglvnd0 \
  vulkan-tools mesa-utils x11-utils \
  xserver-xorg-core xserver-xorg-input-libinput xinit \
  xserver-xorg-video-modesetting \
  fonts-dejavu-core xz-utils zenity procps
apt-get clean
CHROOT

log "installing matching NVIDIA 595.91.07 userspace into the rootfs"
install_nvidia_dir() {
  local src_dir=$1 dst_dir=$2
  mkdir -p "$dst_dir"
  local f base
  for f in "$src_dir"/libnvidia-*.so.* "$src_dir"/libGLX_nvidia.so.* \
           "$src_dir"/libEGL_nvidia.so.* "$src_dir"/libcuda.so.* \
           "$src_dir"/libnvcuvid.so.* "$src_dir"/libnvidia-ml.so.* \
           "$src_dir"/libvdpau_nvidia.so.*; do
    [ -e "$f" ] || continue
    cp -a "$f" "$dst_dir/"
  done
  (
    cd "$dst_dir"
    for f in *.so."${NVIDIA_VERSION}"; do
      [ -e "$f" ] || continue
      base="${f%.so.${NVIDIA_VERSION}}"
      ln -sfn "$f" "${base}.so.1"
      ln -sfn "$f" "${base}.so"
    done
    ln -sfn "libGLX_nvidia.so.${NVIDIA_VERSION}" libGLX_nvidia.so.0
    ln -sfn "libEGL_nvidia.so.${NVIDIA_VERSION}" libEGL_nvidia.so.0
    ln -sfn "libcuda.so.${NVIDIA_VERSION}" libcuda.so.1
    ln -sfn "libnvidia-ml.so.${NVIDIA_VERSION}" libnvidia-ml.so.1
  )
}

install_nvidia_dir "$VENDOR" "${ROOTFS}/usr/lib/x86_64-linux-gnu/nvidia"
install_nvidia_dir "${VENDOR}/32" "${ROOTFS}/usr/lib/i386-linux-gnu/nvidia"

# Mesa GBM loads the NVIDIA backend from this directory. Sommelier needs it
# before Xwayland can present through the NVIDIA render node.
mkdir -p "${ROOTFS}/usr/lib/x86_64-linux-gnu/gbm" \
         "${ROOTFS}/usr/share/egl/egl_external_platform.d" \
         "${ROOTFS}/usr/share/glvnd/egl_vendor.d"
ln -sfn ../nvidia/libnvidia-allocator.so.1 \
  "${ROOTFS}/usr/lib/x86_64-linux-gnu/gbm/nvidia-drm_gbm.so"
if [ -e "${VENDOR}/libnvidia-egl-gbm.so.1.1.3" ]; then
  cp -a "${VENDOR}/libnvidia-egl-gbm.so.1.1.3" "${ROOTFS}/usr/lib/x86_64-linux-gnu/nvidia/"
  ln -sfn libnvidia-egl-gbm.so.1.1.3 "${ROOTFS}/usr/lib/x86_64-linux-gnu/nvidia/libnvidia-egl-gbm.so.1"
fi
if [ -e "${VENDOR}/10_nvidia.json" ]; then
  cp -a "${VENDOR}/10_nvidia.json" "${ROOTFS}/usr/share/glvnd/egl_vendor.d/10_nvidia.json"
fi
if [ -e "${VENDOR}/15_nvidia_gbm.json" ]; then
  cp -a "${VENDOR}/15_nvidia_gbm.json" "${ROOTFS}/usr/share/egl/egl_external_platform.d/15_nvidia_gbm.json"
fi
if [ -e "${VENDOR}/10_nvidia_wayland.json" ]; then
  cp -a "${VENDOR}/10_nvidia_wayland.json" "${ROOTFS}/usr/share/egl/egl_external_platform.d/10_nvidia_wayland.json"
fi

mkdir -p "${ROOTFS}/usr/lib/xorg/modules/drivers" \
         "${ROOTFS}/usr/lib/xorg/modules/extensions" \
         "${ROOTFS}/usr/share/vulkan/icd.d" \
         "${ROOTFS}/usr/share/glvnd/egl_vendor.d" \
         "${ROOTFS}/opt/steam" \
         "${ROOTFS}/etc/X11"

cp -a "${VENDOR}/nvidia_drv.so" "${ROOTFS}/usr/lib/xorg/modules/drivers/nvidia_drv.so"
if [ -e "${VENDOR}/libglxserver_nvidia.so.${NVIDIA_VERSION}" ]; then
  cp -a "${VENDOR}/libglxserver_nvidia.so.${NVIDIA_VERSION}" \
    "${ROOTFS}/usr/lib/xorg/modules/extensions/"
  ln -sfn "libglxserver_nvidia.so.${NVIDIA_VERSION}" \
    "${ROOTFS}/usr/lib/xorg/modules/extensions/libglxserver_nvidia.so"
fi

cat > "${ROOTFS}/usr/share/vulkan/icd.d/nvidia_icd.json" <<EOF
{
    "file_format_version": "1.0.1",
    "ICD": {
        "library_path": "/usr/lib/x86_64-linux-gnu/nvidia/libGLX_nvidia.so.0",
        "api_version": "1.4.329"
    }
}
EOF
cat > "${ROOTFS}/usr/share/vulkan/icd.d/nvidia_icd32.json" <<EOF
{
    "file_format_version": "1.0.1",
    "ICD": {
        "library_path": "/usr/lib/i386-linux-gnu/nvidia/libGLX_nvidia.so.0",
        "api_version": "1.4.329"
    }
}
EOF
cat > "${ROOTFS}/usr/share/glvnd/egl_vendor.d/10_nvidia.json" <<'EOF'
{
    "file_format_version": "1.0.0",
    "ICD": {
        "library_path": "libEGL_nvidia.so.0"
    }
}
EOF

echo /usr/lib/x86_64-linux-gnu/nvidia > "${ROOTFS}/etc/ld.so.conf.d/nvidia.conf"
echo /usr/lib/i386-linux-gnu/nvidia >> "${ROOTFS}/etc/ld.so.conf.d/nvidia.conf"
chroot "$ROOTFS" /sbin/ldconfig

# Proton finds libGLX_nvidia, resolves it into the nvidia/ directory, then
# looks for nvngx.dll in <that directory>/nvidia/wine. The container keeps
# the driver libraries in nvidia/, so the Wine NGX files have to live in
# nvidia/nvidia/wine. The standard nvidia/wine path is installed too.
install_nvidia_wine_ngx() {
  local wine_dir=$1
  mkdir -p "$wine_dir"
  local f
  for f in nvngx.dll _nvngx.dll nvngx_dlssg.dll nvngx_update.exe; do
    if [ -e "${VENDOR}/${f}" ]; then
      install -m 0755 "${VENDOR}/${f}" "${wine_dir}/${f}"
    fi
  done
}
install_nvidia_wine_ngx "${ROOTFS}/usr/lib/x86_64-linux-gnu/nvidia/wine"
install_nvidia_wine_ngx "${ROOTFS}/usr/lib/x86_64-linux-gnu/nvidia/nvidia/wine"
mkdir -p "${ROOTFS}/usr/share/nvidia/ngx"
if [ -e "${VENDOR}/nvoptix.bin" ]; then
  install -m 0444 "${VENDOR}/nvoptix.bin" "${ROOTFS}/usr/share/nvidia/nvoptix.bin"
fi
if [ -x "${VENDOR}/nvidia-ngx-updater" ]; then
  install -m 0755 "${VENDOR}/nvidia-ngx-updater" "${ROOTFS}/usr/bin/nvidia-ngx-updater"
fi
cat > "${ROOTFS}/usr/share/nvidia/nvidia-ngx-conf.json" <<'EOF'
{
    "file_format_version": "1.0.0",
    "ngx_models_path": "/usr/share/nvidia/ngx",
    "allow_ngx_updater": true
}
EOF
# steam user is created later; ownership is fixed after that.

if [ -x "${VENDOR}/nvidia-smi" ]; then
  install -m 0755 "${VENDOR}/nvidia-smi" "${ROOTFS}/usr/bin/nvidia-smi"
fi

steam_launcher_ready() {
  [ -x "${ROOTFS}/opt/steam/steam" ] || [ -x "${ROOTFS}/opt/steam/steam.sh" ] || [ -x "${ROOTFS}/opt/steam/bin_steam.sh" ]
}

if ! steam_launcher_ready; then
  log "downloading Steam bootstrap"
  steam_ok=0
  for url in \
    "$STEAM_TGZ_URL" \
    "https://repo.steampowered.com/steam/archive/stable/steam_latest.tar.gz" \
    "https://cdn.cloudflare.steamstatic.com/client/installer/steam.tar.gz"
  do
    if curl -fL --retry 3 --retry-delay 2 "$url" -o "${OUT_ROOT}/steam_latest.tar.gz"; then
      tar -C "${ROOTFS}/opt/steam" -xzf "${OUT_ROOT}/steam_latest.tar.gz" --strip-components=1
      steam_ok=1
      break
    fi
    log "Steam download failed from ${url}"
  done
  [ "$steam_ok" -eq 1 ] || die "could not download the Steam bootstrap"
fi
if [ -x "${ROOTFS}/opt/steam/steam" ] && [ ! -e "${ROOTFS}/opt/steam/steam.sh" ]; then
  ln -sfn steam "${ROOTFS}/opt/steam/steam.sh"
fi
steam_launcher_ready || die "Steam bootstrap extracted without a launcher"

if ! chroot "$ROOTFS" id steam >/dev/null 2>&1; then
  chroot "$ROOTFS" useradd -m -s /bin/bash -G audio,video steam
fi
chroot "$ROOTFS" chown -R steam:steam /opt/steam /home/steam
mkdir -p "${ROOTFS}/home/steam/.steam" "${ROOTFS}/var/cache/nvidia-shaders" "${ROOTFS}/var/cache/dxvk"
chroot "$ROOTFS" chown -R steam:steam /home/steam /var/cache/nvidia-shaders /var/cache/dxvk
if [ -d "${ROOTFS}/usr/share/nvidia/ngx" ]; then
  chroot "$ROOTFS" chown -R steam:steam /usr/share/nvidia/ngx
fi

install -m 0755 "${REPO_ROOT}/steam/container/steam-launch.sh" \
  "${ROOTFS}/usr/local/bin/steam-launch"

if [ ! -x "${ROOTFS}/usr/local/bin/sommelier" ] || [ ! -x "${ROOTFS}/usr/bin/Xwayland" ]; then
  log "installing sommelier and Xwayland for ChromeOS overlay"
  STEAM_ROOTFS="$ROOTFS" "${REPO_ROOT}/tools/install-sommelier-steam-rootfs.sh"
fi

cat > "${ROOTFS}/etc/X11/xorg-nvidia.conf" <<'EOF'
Section "ServerFlags"
    Option "AutoAddDevices" "true"
    Option "DontVTSwitch" "false"
EndSection

Section "Device"
    Identifier "NVIDIA"
    Driver "nvidia"
    BusID "PCI:1:0:0"
    Option "AllowEmptyInitialConfiguration" "true"
EndSection

Section "Screen"
    Identifier "Screen0"
    Device "NVIDIA"
EndSection

Section "ServerLayout"
    Identifier "Layout0"
    Screen "Screen0"
EndSection
EOF

cleanup_mounts
trap - EXIT

if [ "${SKIP_STEAM_TAR:-0}" = "1" ]; then
  du -sh "$ROOTFS"
else
  log "packing ${OUT_ROOT}/steam-rootfs.tar"
  tar -C "$ROOTFS" -cf "${OUT_ROOT}/steam-rootfs.tar" .
  du -sh "$ROOTFS" "${OUT_ROOT}/steam-rootfs.tar"
fi
log "done"
