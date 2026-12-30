#!/bin/bash
# Incremental Chrome build for nvidia-generic.
# cros_sdk drops newlines from bash -c, so the build runs from a script file.
set -euo pipefail
CROS_CHECKOUT="${CROS_CHECKOUT:-${HOME}/chromiumos}"
INNER="${CROS_CHECKOUT}/chrome_root/src/compile-chrome-inner.sh"
cat > "$INNER" <<'EOF'
#!/bin/bash
set -euo pipefail
SRC=/mnt/host/source/chrome_root/src
CACHE=/mnt/host/source/out/sdk/cache/chromeos-chrome/chrome-src/src/out_cros_nvidia-generic
SYSROOT=/build/nvidia-generic
OUT="$SRC/out_cros_nvidia-generic"
SYSROOT_MOUNT="$SRC/build/cros_cache/chrome-sdk/chroot/nvidia-generic/sysroot"

if [ ! -f "$CACHE/Release/build.ninja" ]; then
  echo "missing cached build.ninja at $CACHE/Release" >&2
  exit 1
fi
if [ ! -d "$SYSROOT/usr" ]; then
  echo "missing board sysroot at $SYSROOT" >&2
  exit 1
fi

sudo mkdir -p "$OUT" "$SYSROOT_MOUNT"
if ! mountpoint -q "$OUT"; then
  sudo mount --bind "$CACHE" "$OUT"
fi
if ! mountpoint -q "$SYSROOT_MOUNT"; then
  sudo mount --bind "$SYSROOT" "$SYSROOT_MOUNT"
fi

cd "$SRC"
export PATH=/mnt/host/depot_tools:$PATH
echo "building chrome from $SRC"
echo "using $OUT/Release"
siso ninja --offline -local_jobs=18 -C out_cros_nvidia-generic/Release section_embedded_chrome_binary chrome
EOF
chmod +x "$INNER"
cd "$CROS_CHECKOUT"
exec ./chromite/bin/cros_sdk --chrome-root="${CROS_CHECKOUT}/chrome_root" -- \
  bash /mnt/host/source/chrome_root/src/compile-chrome-inner.sh
