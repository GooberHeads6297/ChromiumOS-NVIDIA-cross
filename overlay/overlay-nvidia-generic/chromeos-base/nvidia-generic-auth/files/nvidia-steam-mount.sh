#!/bin/sh
# Mount the STEAM partition created in the unused space of the install disk.
set -eu

MNT=/mnt/steam
LOG=/mnt/stateful_partition/unencrypted/nvidia-steam.log
mkdir -p "$MNT"
mkdir -p /mnt/stateful_partition/unencrypted 2>/dev/null || true

log() {
  echo "[steam-mount] $*"
  echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) [steam-mount] $*" >>"$LOG" 2>/dev/null || true
}

# The Debian rootfs is unlabeled. This local GPU test image runs Steam from it,
# so drop SELinux to permissive before mounting or chrooting into STEAM.
if command -v getenforce >/dev/null 2>&1; then
  mode=$(getenforce 2>/dev/null || echo unknown)
  log "selinux=${mode}"
  if [ "$mode" = "Enforcing" ] && command -v setenforce >/dev/null 2>&1; then
    setenforce 0 && log "setenforce 0" || log "setenforce 0 failed"
  fi
fi

already_mounted() {
  mountpoint -q "$MNT" 2>/dev/null && return 0
  findmnt -n "$MNT" >/dev/null 2>&1
}

if already_mounted; then
  mount -o remount,rw,exec,dev,suid "$MNT" 2>/dev/null || true
  mkdir -p "$MNT/steam-container"
  chmod a+rx "$MNT" 2>/dev/null || true
  log "already mounted $(findmnt -no SOURCE,OPTIONS "$MNT" 2>/dev/null || true)"
  exit 0
fi

dev=""
if [ -e /dev/disk/by-label/STEAM ]; then
  dev=/dev/disk/by-label/STEAM
else
  for d in /dev/nvme*n*p* /dev/sd*[0-9]*; do
    [ -b "$d" ] || continue
    label=$(lsblk -no LABEL "$d" 2>/dev/null | head -n1 || true)
    partlabel=$(lsblk -no PARTLABEL "$d" 2>/dev/null | head -n1 || true)
    if [ "$label" = "STEAM" ] || [ "$partlabel" = "STEAM" ]; then
      dev=$d
      break
    fi
  done
fi

[ -n "$dev" ] || { log "STEAM partition not found"; exit 0; }

if ! mount -t ext4 -o rw,exec,dev,suid "$dev" "$MNT"; then
  if already_mounted; then
    mount -o remount,rw,exec,dev,suid "$MNT" 2>/dev/null || true
    mkdir -p "$MNT/steam-container"
    log "already mounted after race $(findmnt -no SOURCE,OPTIONS "$MNT" 2>/dev/null || true)"
    exit 0
  fi
  log "mount failed for $dev"
  dmesg 2>/dev/null | tail -n 20 >>"$LOG" 2>/dev/null || true
  exit 1
fi
mount -o remount,rw,exec,dev,suid "$MNT" 2>/dev/null || true
mkdir -p "$MNT/steam-container"
chmod a+rx "$MNT" 2>/dev/null || true
log "mounted $dev on $MNT $(findmnt -no OPTIONS "$MNT" 2>/dev/null || true)"
