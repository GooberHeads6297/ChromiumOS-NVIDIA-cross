#!/bin/bash
# Install Chrome helpers, launcher scripts, and optional Chrome onto the local target disk.
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "must run as root" >&2; exit 1; }

REPO_ROOT="${REPO_ROOT:-}"
if [ -z "$REPO_ROOT" ]; then
  echo "REPO_ROOT is required" >&2
  exit 1
fi
# shellcheck source=/dev/null
. "$REPO_ROOT/safety/limits.conf"
if [ -r "$REPO_ROOT/safety/machine.local.conf" ]; then
  # shellcheck source=/dev/null
  . "$REPO_ROOT/safety/machine.local.conf"
fi

TARGET_SERIAL="$(printf '%s' "${INSTALL_TARGET_SERIAL:-}" | tr -cd '[:alnum:]' | tr '[:lower:]' '[:upper:]')"
[ -n "$TARGET_SERIAL" ] || { echo "INSTALL_TARGET_SERIAL is unset in safety/machine.local.conf" >&2; exit 1; }

FORBIDDEN=()
for serial in ${FORBIDDEN_DISK_SERIALS:-}; do
  FORBIDDEN+=("$(printf '%s' "$serial" | tr -cd '[:alnum:]' | tr '[:lower:]' '[:upper:]')")
done

AUTH="$REPO_ROOT/overlay/overlay-nvidia-generic/chromeos-base/nvidia-generic-auth/files"
CHROME_SRC=/tmp/chrome-nvidia-install
INSTALL_CHROME="${INSTALL_CHROME:-0}"

normalize() { printf '%s' "$1" | tr -cd '[:alnum:]' | tr '[:lower:]' '[:upper:]'; }
disk_serial() {
  local dev="$1" serial=""
  serial=$(lsblk -ndo SERIAL "$dev" 2>/dev/null | head -n1 || true)
  if [ -z "$serial" ] && [ -r "/sys/block/$(basename "$dev")/device/serial" ]; then
    serial=$(cat "/sys/block/$(basename "$dev")/device/serial")
  fi
  normalize "$serial"
}

echo "=== block devices ==="
lsblk -o NAME,SIZE,TYPE,SERIAL,LABEL,PARTLABEL,FSTYPE

DEV=""
for cand in /dev/sd? /dev/nvme?n?; do
  [ -b "$cand" ] || continue
  serial=$(disk_serial "$cand")
  echo "candidate $cand serial=$serial"
  for bad in "${FORBIDDEN[@]}"; do
    if [ -n "$bad" ] && [ "$serial" = "$bad" ]; then
      echo "skipping protected serial $serial on $cand"
      continue 2
    fi
  done
  [ "$serial" = "$TARGET_SERIAL" ] && DEV="$cand"
done
[ -n "$DEV" ] || { echo "target serial not found" >&2; exit 1; }
echo "using $DEV serial $(disk_serial "$DEV")"

label_of() {
  local l
  l=$(lsblk -no LABEL "$1" 2>/dev/null | sed '/^$/d' | head -n1)
  [ -n "$l" ] && { printf '%s\n' "$l"; return; }
  lsblk -no PARTLABEL "$1" 2>/dev/null | sed '/^$/d' | head -n1
}

ROOTA=""; STEAM=""
shopt -s nullglob
for part in "${DEV}"p* "${DEV}"[0-9]*; do
  [ -b "$part" ] || continue
  case "$(label_of "$part")" in
    ROOT-A) ROOTA="$part" ;;
    STEAM) STEAM="$part" ;;
  esac
done
shopt -u nullglob
[ -n "$ROOTA" ] || { echo "ROOT-A not found" >&2; exit 1; }

MNT=$(mktemp -d /tmp/cros-helpers-XXXXXX)
STEAM_MNT=$(mktemp -d /tmp/cros-steam-XXXXXX)
cleanup() {
  umount "$MNT" 2>/dev/null || true
  umount "$STEAM_MNT" 2>/dev/null || true
  rmdir "$MNT" 2>/dev/null || true
  rmdir "$STEAM_MNT" 2>/dev/null || true
}
trap cleanup EXIT

mount -o rw "$ROOTA" "$MNT" || mount -o rw,noload "$ROOTA" "$MNT"
install -d -m 0755 "$MNT/usr/sbin" "$MNT/etc/init" \
  "$MNT/usr/share/chromiumos-nvidia-cross" \
  "$MNT/usr/share/chromiumos-nvidia-cross/icons"

install -m 0755 "$AUTH/nvidia-steam-launch-watch.sh" "$MNT/usr/sbin/nvidia-steam-launch-watch"
install -m 0644 "$AUTH/nvidia-steam-launch-watch.conf" "$MNT/etc/init/nvidia-steam-launch-watch.conf"
install -m 0755 "$AUTH/setup-steam-container-host.sh" "$MNT/usr/sbin/setup-steam-container"
install -m 0755 "$AUTH/setup-steam-container.sh" "$MNT/usr/share/chromiumos-nvidia-cross/setup-steam-container.sh"
install -m 0755 "$AUTH/steam-launch.sh" "$MNT/usr/share/chromiumos-nvidia-cross/steam-launch.sh"
install -m 0755 "$AUTH/nvidia-xdg-open.sh" "$MNT/usr/share/chromiumos-nvidia-cross/nvidia-xdg-open.sh"
install -m 0755 "$AUTH/overlay-app-launch.sh" "$MNT/usr/share/chromiumos-nvidia-cross/overlay-app-launch.sh"
install -m 0755 "$AUTH/minecraft-launch.sh" "$MNT/usr/share/chromiumos-nvidia-cross/minecraft-launch.sh"
install -m 0755 "$AUTH/set-display-name.sh" "$MNT/usr/sbin/set-display-name"
install -m 0644 "$AUTH/icons/minecraft.png" "$MNT/usr/share/chromiumos-nvidia-cross/icons/minecraft.png"
rm -f "$MNT/usr/share/chromiumos-nvidia-cross/sober-launch.sh" \
  "$MNT/usr/share/chromiumos-nvidia-cross/icons/sober.png"
find "$MNT/usr/share/chromiumos-nvidia-cross" \( -iname '*sober*' -o -iname '*vinegarhq*' \) -print0 2>/dev/null \
  | xargs -0 -r rm -rf

if [ "$INSTALL_CHROME" = "1" ]; then
  [ -x "$CHROME_SRC/chrome" ] || { echo "missing stripped chrome" >&2; exit 1; }
  [ -f "$CHROME_SRC/resources.pak" ] || { echo "missing resources.pak" >&2; exit 1; }
  grep -a -q 'local.minecraft' "$CHROME_SRC/chrome"
  grep -a -q 'local.terminal' "$CHROME_SRC/chrome"
  grep -a -q 'wine-preloader' "$CHROME_SRC/chrome"
  grep -a -q '/usr/share/chromiumos-nvidia-cross/icons/minecraft.png' "$CHROME_SRC/chrome"
  if grep -a -q 'local.sober' "$CHROME_SRC/chrome"; then
    echo "chrome still contains the Sober launcher" >&2
    exit 1
  fi
  install -m 0755 "$CHROME_SRC/chrome" "$MNT/opt/google/chrome/chrome"
  install -m 0644 "$CHROME_SRC/resources.pak" "$MNT/opt/google/chrome/resources.pak"
  grep -a -q 'local.minecraft' "$MNT/opt/google/chrome/chrome"
  grep -a -q '/usr/share/chromiumos-nvidia-cross/icons/minecraft.png' "$MNT/opt/google/chrome/chrome"
  if grep -a -q 'local.sober' "$MNT/opt/google/chrome/chrome"; then
    echo "installed chrome still contains the Sober launcher" >&2
    exit 1
  fi
fi

if [ -n "$STEAM" ]; then
  mount -o rw "$STEAM" "$STEAM_MNT" || mount -o rw,noload "$STEAM" "$STEAM_MNT"
  ROOTFS="$STEAM_MNT/steam-container/rootfs"
  if [ -d "$ROOTFS/usr/local/bin" ]; then
    install -m 0755 "$AUTH/overlay-app-launch.sh" "$ROOTFS/usr/local/bin/overlay-app-launch"
    install -m 0755 "$AUTH/minecraft-launch.sh" "$ROOTFS/usr/local/bin/minecraft-launch"
    install -m 0755 "$AUTH/steam-launch.sh" "$ROOTFS/usr/local/bin/steam-launch"
    rm -f "$ROOTFS/usr/local/bin/sober-launch"
    rm -rf "$ROOTFS/var/lib/sober-audio" \
      "$ROOTFS/root/.var/app/org.vinegarhq.Sober" \
      "$ROOTFS/home/steam/.var/app/org.vinegarhq.Sober" \
      "$ROOTFS/var/lib/flatpak/app/org.vinegarhq.Sober" \
      "$ROOTFS/var/lib/flatpak/runtime/org.vinegarhq.Sober" \
      "$ROOTFS/root/.local/share/flatpak/app/org.vinegarhq.Sober" \
      "$ROOTFS/home/steam/.local/share/flatpak/app/org.vinegarhq.Sober"
    find "$ROOTFS" \( -iname '*sober*' -o -iname '*vinegarhq*' \) -print0 2>/dev/null \
      | xargs -0 -r rm -rf
  fi
fi

echo "=== verify ==="
grep -q 'launch_action terminal' "$MNT/usr/sbin/nvidia-steam-launch-watch"
grep -q 'do_minecraft' "$MNT/usr/share/chromiumos-nvidia-cross/setup-steam-container.sh"
grep -q 'run_overlay_client' "$MNT/usr/share/chromiumos-nvidia-cross/setup-steam-container.sh"
if grep -q 'do_sober\|nvidia-launch-sober' \
  "$MNT/usr/share/chromiumos-nvidia-cross/setup-steam-container.sh" \
  "$MNT/usr/sbin/nvidia-steam-launch-watch"; then
  echo "Sober support is still present in installed helpers" >&2
  exit 1
fi
ls -l "$MNT/usr/sbin/setup-steam-container" "$MNT/usr/sbin/nvidia-steam-launch-watch" \
  "$MNT/usr/share/chromiumos-nvidia-cross/icons/minecraft.png"
sync
echo "helpers installed on the local target disk"
