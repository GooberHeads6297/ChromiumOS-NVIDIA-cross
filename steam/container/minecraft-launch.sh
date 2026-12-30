#!/bin/bash
set -uo pipefail
if [ -x /usr/bin/minecraft-launcher ]; then
    exec /usr/local/bin/overlay-app-launch /usr/bin/minecraft-launcher "$@"
fi
if [ -x /opt/minecraft-launcher/minecraft-launcher ]; then
    exec /usr/local/bin/overlay-app-launch /opt/minecraft-launcher/minecraft-launcher "$@"
fi
echo "Minecraft launcher is not installed" >&2
exit 1
