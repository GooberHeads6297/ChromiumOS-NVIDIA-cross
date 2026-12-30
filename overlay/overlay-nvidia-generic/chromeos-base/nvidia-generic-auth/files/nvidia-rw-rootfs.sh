#!/bin/sh
# Remount the ChromeOS rootfs read-write and drop noexec on user homes so
# crosh can install and run local Linux binaries.
set -eu

mount -o remount,rw / 2>/dev/null || true

for m in /home /home/chronos /home/user /tmp /usr/local /mnt/stateful_partition; do
  if findmnt -n "$m" >/dev/null 2>&1 || [ -d "$m" ]; then
    mount -o remount,rw,exec "$m" 2>/dev/null || \
      mount -o remount,exec "$m" 2>/dev/null || true
  fi
done

mkdir -p /usr/local/bin /usr/local/sbin /usr/local/steam-container \
  /mnt/stateful_partition/unencrypted/steam-container 2>/dev/null || true

root_opts=$(findmnt -no OPTIONS / 2>/dev/null || echo unknown)
echo "rootfs options: ${root_opts}"
