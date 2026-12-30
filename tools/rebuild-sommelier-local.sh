#!/bin/bash
set -euo pipefail
ROOTFS="${STEAM_ROOTFS:-${HOME}/steam-container/rootfs}"
SRC="${SOMMELIER_SRC:-${HOME}/chromiumos/src/platform2/vm_tools/sommelier}"
[ "$(id -u)" -eq 0 ] || { echo "need root"; exit 1; }
[ -f "$SRC/sommelier-window.cc" ] || { echo "missing sommelier source"; exit 1; }
grep -q 'hidden 2x1 placeholder' "$SRC/sommelier-window.cc"
mountpoint -q "$ROOTFS/proc" || mount -t proc proc "$ROOTFS/proc"
mountpoint -q "$ROOTFS/sys" || mount -t sysfs sys "$ROOTFS/sys"
if ! mountpoint -q "$ROOTFS/dev"; then
  mount --rbind /dev "$ROOTFS/dev"
  mount --make-rslave "$ROOTFS/dev"
fi
rm -rf "$ROOTFS/tmp/sommelier-src" "$ROOTFS/tmp/sommelier-build"
mkdir -p "$ROOTFS/tmp/sommelier-src"
cp -a "$SRC/." "$ROOTFS/tmp/sommelier-src/"
grep -q 'hidden 2x1 placeholder' "$ROOTFS/tmp/sommelier-src/sommelier-window.cc"
chroot "$ROOTFS" /bin/bash -euo pipefail <<'CHROOT'
meson setup /tmp/sommelier-build /tmp/sommelier-src \
  --prefix=/usr/local \
  -Dwith_tests=false \
  -Dtracing=false \
  -Dgamepad=false \
  -Dquirks=false \
  -Dxwayland_path=/usr/bin/Xwayland \
  -Dxwayland_gl_driver_path=/usr/lib/x86_64-linux-gnu/nvidia
ninja -C /tmp/sommelier-build
install -m 0755 /tmp/sommelier-build/sommelier /usr/local/bin/sommelier
CHROOT
echo "built $(stat -c '%s %y' "$ROOTFS/usr/local/bin/sommelier")"
