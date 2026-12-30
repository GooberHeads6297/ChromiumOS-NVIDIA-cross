#!/bin/sh
# Boot-time Steam prep: permissive SELinux and a writable STEAM mount.
set -eu
LOG=/mnt/stateful_partition/unencrypted/nvidia-steam.log
mkdir -p /mnt/stateful_partition/unencrypted 2>/dev/null || true
if [ -f "$LOG" ] && [ "$(wc -c < "$LOG")" -gt 65536 ]; then
  mv -f "$LOG" "${LOG}.prev" 2>/dev/null || true
fi
echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) [steam-prepare] start" >>"$LOG" 2>/dev/null || true
if [ -x /usr/sbin/nvidia-rw-rootfs ]; then
  /usr/sbin/nvidia-rw-rootfs >>"$LOG" 2>&1 || true
fi
if [ -x /usr/sbin/nvidia-steam-mount ]; then
  /usr/sbin/nvidia-steam-mount >>"$LOG" 2>&1 || true
fi
echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) [steam-prepare] done" >>"$LOG" 2>/dev/null || true
