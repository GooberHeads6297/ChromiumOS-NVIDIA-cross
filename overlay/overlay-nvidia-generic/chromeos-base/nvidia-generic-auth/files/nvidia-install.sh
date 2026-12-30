#!/bin/sh
# Install a local file or directory onto the ChromeOS rootfs from crosh.
#
#   nvidia-install ./my-tool
#   nvidia-install ./my-tool /usr/local/bin/my-tool
#   nvidia-install ./steam/container /usr/local/steam
#
# Remounts the rootfs first. Directories are copied recursively.
set -eu

if [ "$(id -u)" -ne 0 ]; then
  echo "nvidia-install: run with sudo" >&2
  exit 1
fi

src=${1:-}
dst=${2:-}
if [ -z "$src" ]; then
  echo "usage: nvidia-install <src> [dest]" >&2
  exit 1
fi
if [ ! -e "$src" ]; then
  echo "nvidia-install: missing $src" >&2
  exit 1
fi

/usr/sbin/nvidia-rw-rootfs >/dev/null

if [ -z "$dst" ]; then
  base=$(basename "$src")
  if [ -d "$src" ]; then
    dst="/usr/local/${base}"
  else
    dst="/usr/local/bin/${base}"
  fi
fi

mkdir -p "$(dirname "$dst")"
if [ -d "$src" ]; then
  mkdir -p "$dst"
  cp -a "$src"/. "$dst"/
else
  cp -a "$src" "$dst"
  chmod a+rx "$dst" 2>/dev/null || true
fi

echo "installed ${src} -> ${dst}"
