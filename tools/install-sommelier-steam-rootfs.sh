#!/bin/bash
# Build ChromeOS sommelier into the Debian Steam rootfs so Steam can overlay Ash.
# Termina is unused. Sommelier talks to the host Wayland socket with --display=.
set -euo pipefail

ROOTFS="${STEAM_ROOTFS:-${HOME}/steam-container/rootfs}"
SRC="${SOMMELIER_SRC:-${HOME}/chromiumos/src/platform2/vm_tools/sommelier}"
BUILD_DIR=/tmp/sommelier-build

log() { printf '[install-sommelier] %s\n' "$*"; }
die() { printf '[install-sommelier] ERROR %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "run as root: sudo $0"
[ -x "${ROOTFS}/bin/bash" ] || die "Steam rootfs missing: ${ROOTFS}"
[ -f "${SRC}/meson.build" ] || die "sommelier source missing: ${SRC}"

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

log "installing sommelier build dependencies and Xwayland"
chroot "$ROOTFS" /bin/bash -euo pipefail <<'CHROOT'
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends \
  meson ninja-build g++ pkg-config \
  python3 python3-jinja2 \
  wayland-protocols libwayland-dev libwayland-bin \
  libxcb1-dev libxcb-composite0-dev libxcb-shape0-dev libxcb-xfixes0-dev \
  libxkbcommon-dev libdrm-dev libgbm-dev libpixman-1-dev \
  xwayland xkb-data
apt-get clean
CHROOT

log "copying sommelier source into the rootfs"
rm -rf "${ROOTFS}/tmp/sommelier-src" "${ROOTFS}${BUILD_DIR}"
mkdir -p "${ROOTFS}/tmp/sommelier-src"
cp -a "${SRC}/." "${ROOTFS}/tmp/sommelier-src/"
grep -q 'virtgpu is not the only device that needs an explicit wait' \
  "${ROOTFS}/tmp/sommelier-src/compositor/sommelier-linux-dmabuf.cc" \
  || die "sommelier source is missing the NVIDIA dma-buf wait"
grep -q 'sommelier-linear-formats' \
  "${ROOTFS}/tmp/sommelier-src/compositor/sommelier-linux-dmabuf.cc" \
  || die "sommelier source is missing the LINEAR format table rewrite"

log "building sommelier"
chroot "$ROOTFS" /bin/bash -euo pipefail <<CHROOT
meson setup ${BUILD_DIR} /tmp/sommelier-src \
  --prefix=/usr/local \
  -Dwith_tests=false \
  -Dtracing=false \
  -Dgamepad=false \
  -Dquirks=false \
  -Dxwayland_path=/usr/bin/Xwayland \
  -Dxwayland_gl_driver_path=/usr/lib/x86_64-linux-gnu/nvidia
ninja -C ${BUILD_DIR}
install -m 0755 ${BUILD_DIR}/sommelier /usr/local/bin/sommelier
CHROOT

[ -x "${ROOTFS}/usr/local/bin/sommelier" ] || die "sommelier was not installed"
[ -x "${ROOTFS}/usr/bin/Xwayland" ] || die "Xwayland was not installed"
chroot "$ROOTFS" /usr/local/bin/sommelier --help >/dev/null
log "sommelier and Xwayland are ready in ${ROOTFS}"
