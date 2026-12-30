#!/bin/bash
# Launch one desktop app inside the Steam container as user steam.
set -uo pipefail

if [ "$#" -lt 1 ]; then
    echo "usage: overlay-app-launch <command> [args...]" >&2
    exit 1
fi

export DISPLAY="${DISPLAY:-:0}"
export LD_LIBRARY_PATH="/usr/lib/x86_64-linux-gnu/nvidia:/usr/lib/i386-linux-gnu/nvidia:${LD_LIBRARY_PATH:-}"
export VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/nvidia_icd.json
unset __GLX_VENDOR_LIBRARY_NAME
unset __EGL_VENDOR_LIBRARY_FILENAMES

if [ "$(id -u)" -eq 0 ] && id steam >/dev/null 2>&1; then
    export HOME=/home/steam
    export USER=steam
    export LOGNAME=steam
    if command -v runuser >/dev/null 2>&1; then
        exec runuser -u steam --preserve-environment -- "$0" "$@"
    fi
    exec setpriv --reuid=steam --regid=steam --init-groups -- "$0" "$@"
fi

if [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ] && command -v dbus-launch >/dev/null 2>&1; then
    eval "$(dbus-launch --sh-syntax)"
    export DBUS_SESSION_BUS_ADDRESS DBUS_SESSION_BUS_PID
fi

exec "$@"
