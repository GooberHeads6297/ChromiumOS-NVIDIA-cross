#!/bin/bash
# Strip the local nvidia-generic Chrome build for install onto the local target disk.
set -euo pipefail
CROS_CHECKOUT="${CROS_CHECKOUT:-${HOME}/chromiumos}"
OUT="${CROS_CHECKOUT}/out/sdk/cache/chromeos-chrome/chrome-src/src/out_cros_nvidia-generic/Release"
SRC=/tmp/chrome-nvidia-install
mkdir -p "$SRC"
STRIP=""
for cand in \
  "${CROS_CHECKOUT}/out/sdk/cache/chromeos-chrome/chrome-src/src/third_party/llvm-build/Release+Asserts/bin/llvm-strip" \
  "${CROS_CHECKOUT}/src/third_party/llvm-build/Release+Asserts/bin/llvm-strip" \
  "$(command -v llvm-strip || true)" \
  "$(command -v strip || true)"; do
  if [ -n "$cand" ] && [ -x "$cand" ]; then
    STRIP="$cand"
    break
  fi
done
[ -n "$STRIP" ] || { echo "no strip tool found" >&2; exit 1; }
echo "using strip $STRIP"
echo "=== source binary ==="
ls -lh --full-time "$OUT/chrome" "$OUT/resources.pak"
grep -a -q 'local.terminal' "$OUT/chrome"
grep -a -q 'local.steam.files' "$OUT/chrome"
grep -a -q '/run/nvidia-ash/browse' "$OUT/chrome"
grep -a -q 'nvidia-display-name' "$OUT/chrome"
grep -a -q 'CanSampleProcess' "$OUT/chrome"
grep -a -q 'ReadProcessResidentMemory' "$OUT/chrome"
grep -a -q 'wine-preloader' "$OUT/chrome"
grep -a -q 'local.minecraft' "$OUT/chrome"
grep -a -q '/tmp/nvidia-launch-minecraft' "$OUT/chrome"
grep -a -q '/usr/share/chromiumos-nvidia-cross/icons/minecraft.png' "$OUT/chrome"
if grep -a -q 'local.sober' "$OUT/chrome" || grep -a -q '/tmp/nvidia-launch-sober' "$OUT/chrome"; then
  echo "chrome still contains the Sober launcher" >&2
  exit 1
fi
echo "=== copying chrome for strip ==="
cp -f "$OUT/chrome" "$SRC/chrome"
chmod 0755 "$SRC/chrome"
echo "=== stripping ==="
"$STRIP" --strip-all "$SRC/chrome"
cp -f "$OUT/resources.pak" "$SRC/resources.pak"
chmod 0644 "$SRC/resources.pak"
echo "=== stripped output ==="
ls -lh --full-time "$SRC/chrome" "$SRC/resources.pak"
file "$SRC/chrome"
grep -a -q 'local.terminal' "$SRC/chrome"
grep -a -q 'local.steam.files' "$SRC/chrome"
grep -a -q '/run/nvidia-ash/browse' "$SRC/chrome"
grep -a -q 'wine-preloader' "$SRC/chrome"
grep -a -q 'steamapps' "$SRC/chrome"
grep -a -q '/home/steam' "$SRC/chrome"
grep -a -q 'local.minecraft' "$SRC/chrome"
grep -a -q '/tmp/nvidia-launch-minecraft' "$SRC/chrome"
grep -a -q '/usr/share/chromiumos-nvidia-cross/icons/minecraft.png' "$SRC/chrome"
if grep -a -q 'local.sober' "$SRC/chrome" || grep -a -q '/tmp/nvidia-launch-sober' "$SRC/chrome"; then
  echo "stripped chrome still contains the Sober launcher" >&2
  exit 1
fi
echo "strip complete"
