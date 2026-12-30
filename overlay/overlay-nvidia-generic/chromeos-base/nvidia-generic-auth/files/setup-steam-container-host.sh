#!/bin/bash
# Host wrapper: prepare STEAM, then run the container helper.
# If the desktop shell cannot mount, rerun the same action from init.
set -euo pipefail

LOG=/mnt/stateful_partition/unencrypted/nvidia-steam.log
mkdir -p /mnt/stateful_partition/unencrypted 2>/dev/null || true

if [ -x /usr/sbin/nvidia-rw-rootfs ]; then
  /usr/sbin/nvidia-rw-rootfs >/dev/null || true
fi
if [ -x /usr/sbin/nvidia-steam-mount ]; then
  /usr/sbin/nvidia-steam-mount || true
fi
if [ -z "${CONTAINER_ROOT:-}" ]; then
  if findmnt -n /mnt/steam >/dev/null 2>&1; then
    export CONTAINER_ROOT=/mnt/steam/steam-container
  else
    echo "STEAM partition is not mounted" >&2
    exit 1
  fi
fi
mkdir -p "$CONTAINER_ROOT"

can_mount() {
  local probe="${CONTAINER_ROOT}/.mount-probe"
  mkdir -p "$probe"
  if mount -t tmpfs tmpfs "$probe" 2>/dev/null; then
    umount "$probe" 2>/dev/null || true
    rmdir "$probe" 2>/dev/null || true
    return 0
  fi
  rmdir "$probe" 2>/dev/null || true
  return 1
}

stop_leftover_overlay() {
  if status nvidia-steam-setup 2>/dev/null | grep -q start/running; then
    echo "[steam-container] stopping leftover Steam overlay job" | tee -a "$LOG" >&2
    stop nvidia-steam-setup || initctl stop nvidia-steam-setup || true
  fi
  pkill -f /usr/local/bin/sommelier 2>/dev/null || true
  pkill -f /usr/local/bin/Xwayland-steam 2>/dev/null || true
  rm -f /run/nvidia-steam-status
}

if [ "${NVIDIA_STEAM_FROM_INIT:-0}" != "1" ] && ! can_mount; then
  echo "[steam-container] desktop shell cannot mount; rerunning from init" | tee -a "$LOG" >&2
  # Ctrl+C only kills this Crosh waiter. The init task keeps running unless
  # the wrapper stops it, which blocks the next Steam, Minecraft, or ProtonUp launch.
  trap 'stop_leftover_overlay; exit 130' INT TERM
  stop_leftover_overlay
  printf '%s\n' "${*:-verify}" >/run/nvidia-steam-action
  rm -f /run/nvidia-steam-status
  if ! start nvidia-steam-setup; then
    if status nvidia-steam-setup 2>/dev/null | grep -q start/running; then
      echo "[steam-container] init job already running; waiting for it" | tee -a "$LOG" >&2
      while [ ! -f /run/nvidia-steam-status ]; do
        sleep 1
      done
    else
      initctl start nvidia-steam-setup || true
    fi
  fi
  if [ -f "$LOG" ]; then
    tail -n 80 "$LOG"
  fi
  status=$(cat /run/nvidia-steam-status 2>/dev/null || echo 1)
  exit "$status"
fi

exec /usr/share/chromiumos-nvidia-cross/setup-steam-container.sh "$@"
