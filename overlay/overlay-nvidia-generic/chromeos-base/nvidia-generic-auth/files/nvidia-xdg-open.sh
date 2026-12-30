#!/bin/sh
# Steam "Browse local files" calls xdg-open. Hand the path to Ash Files.
REQ_DIR=/run/nvidia-ash
REQ="$REQ_DIR/browse"
ROOTFS_HOST=/mnt/steam/steam-container/rootfs

mkdir -p "$REQ_DIR"
chmod 0777 "$REQ_DIR" 2>/dev/null || true

target="${1:-}"
case "$target" in
  file://*) target="${target#file://}" ;;
esac

if [ -z "$target" ]; then
  target="$ROOTFS_HOST/home/steam/.local/share/Steam/steamapps"
fi

case "$target" in
  /*) ;;
  *) target="$(pwd)/$target" ;;
esac

# Container paths are rooted at the Steam rootfs on the host.
case "$target" in
  /mnt/steam/*) host_path="$target" ;;
  *) host_path="$ROOTFS_HOST$target" ;;
esac

if [ -f "$host_path" ]; then
  host_path="$(dirname "$host_path")"
fi

printf '%s\n' "$host_path" > "$REQ"
chmod 0666 "$REQ" 2>/dev/null || true
exit 0
