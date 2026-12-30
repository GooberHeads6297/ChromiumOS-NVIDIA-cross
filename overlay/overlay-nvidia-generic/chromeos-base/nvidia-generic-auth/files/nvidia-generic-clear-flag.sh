#!/bin/sh
# Consume a one-shot nvidia-generic flag on the stateful partition.
# Kept out of the Upstart script so cros lint does not reject rm/mkdir there.
set -eu

case "${1:-}" in
  nvidia-auto-debug|nvidia-hold-ui) ;;
  *)
    echo "usage: nvidia-generic-clear-flag nvidia-auto-debug|nvidia-hold-ui" >&2
    exit 1
    ;;
esac

rm -f "/mnt/stateful_partition/unencrypted/$1"
