#!/bin/sh
# Save the local account display name for Ash to apply.
# Usage: set-display-name "Your Name"
NAME_FILE=/mnt/stateful_partition/unencrypted/nvidia-display-name
if [ -z "${1:-}" ]; then
  if [ -f "$NAME_FILE" ]; then
    cat "$NAME_FILE"
  else
    echo "usage: set-display-name \"Your Name\"" >&2
    exit 1
  fi
  exit 0
fi
printf '%s\n' "$*" > "$NAME_FILE"
chmod 0644 "$NAME_FILE"
echo "display name saved; it appears after the next launcher refresh or login"
