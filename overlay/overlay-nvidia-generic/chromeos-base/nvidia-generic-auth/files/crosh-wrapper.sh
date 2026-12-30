#!/bin/sh
# Force crosh developer commands so `shell` is available on this GRUB install.
# Chrome may omit --dev when crossystem cros_debug is missing.
REAL=/usr/bin/crosh.real
if [ ! -x "$REAL" ]; then
  echo "crosh.real missing" >&2
  exit 127
fi

has_dev=0
for arg in "$@"; do
  case "$arg" in
    --dev|--dev=true|--dev=false) has_dev=1 ;;
    --) break ;;
  esac
done

if [ "$has_dev" -eq 1 ]; then
  exec "$REAL" "$@"
fi
exec "$REAL" --dev "$@"
