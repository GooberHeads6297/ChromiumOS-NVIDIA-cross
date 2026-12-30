#!/bin/sh
# Run the Steam container helper from init, outside the desktop shell.
set -eu
ACTION_FILE=/run/nvidia-steam-action
STATUS_FILE=/run/nvidia-steam-status
LOG=/mnt/stateful_partition/unencrypted/nvidia-steam.log
action=$(cat "$ACTION_FILE" 2>/dev/null || echo verify)
mkdir -p /mnt/stateful_partition/unencrypted 2>/dev/null || true
echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) [steam-setup] action=${action}" >>"$LOG" 2>/dev/null || true
export NVIDIA_STEAM_FROM_INIT=1
stop_overlay_children() {
  pkill -f /usr/local/bin/sommelier 2>/dev/null || true
  pkill -f /usr/local/bin/Xwayland-steam 2>/dev/null || true
  pkill -f /usr/sbin/setup-steam-container 2>/dev/null || true
}
trap 'stop_overlay_children; exit 130' INT TERM
set +e
# The action file can carry extra arguments, such as install-app and a package path.
set -f
# shellcheck disable=SC2086
set -- $action
set +f
if command -v stdbuf >/dev/null 2>&1; then
  stdbuf -oL -eL /usr/sbin/setup-steam-container "$@" >>"$LOG" 2>&1
else
  /usr/sbin/setup-steam-container "$@" >>"$LOG" 2>&1
fi
rc=$?
if [ -f /usr/local/tmp/gbm-compat.log ]; then
  cp -f /usr/local/tmp/gbm-compat.log /mnt/stateful_partition/unencrypted/nvidia-gbm-compat.log 2>/dev/null || true
fi
if [ -f /usr/local/tmp/drm-addfb.log ]; then
  cp -f /usr/local/tmp/drm-addfb.log /mnt/stateful_partition/unencrypted/nvidia-drm-addfb.log 2>/dev/null || true
fi
if [ -f /mnt/steam/steam-container/rootfs/tmp/xwayland-steam.log ]; then
  cp -f /mnt/steam/steam-container/rootfs/tmp/xwayland-steam.log /mnt/stateful_partition/unencrypted/nvidia-xwayland-steam.log 2>/dev/null || true
fi
for steam_logs in \
  /mnt/steam/steam-container/rootfs/home/steam/.local/share/Steam/logs \
  /mnt/steam/steam-container/rootfs/home/steam/.steam/steam/logs; do
  if [ -d "$steam_logs" ]; then
    [ -f "$steam_logs/webhelper_gpu.txt" ] && cp -f "$steam_logs/webhelper_gpu.txt" /mnt/stateful_partition/unencrypted/nvidia-steam-gpu.txt 2>/dev/null || true
    [ -f "$steam_logs/webhelper.txt" ] && cp -f "$steam_logs/webhelper.txt" /mnt/stateful_partition/unencrypted/nvidia-steam-webhelper.txt 2>/dev/null || true
    [ -f "$steam_logs/console-linux.txt" ] && cp -f "$steam_logs/console-linux.txt" /mnt/stateful_partition/unencrypted/nvidia-steam-console.txt 2>/dev/null || true
    [ -f "$steam_logs/updateui_child.txt" ] && cp -f "$steam_logs/updateui_child.txt" /mnt/stateful_partition/unencrypted/nvidia-steam-updateui.txt 2>/dev/null || true
    break
  fi
done
if [ -f /mnt/stateful_partition/unencrypted/nvidia-steam.log ]; then
  tail -n 200 /mnt/stateful_partition/unencrypted/nvidia-steam.log > /mnt/stateful_partition/unencrypted/nvidia-steam-launch-tail.log 2>/dev/null || true
fi
set -e
echo "$rc" >"$STATUS_FILE"
echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) [steam-setup] exit=${rc}" >>"$LOG" 2>/dev/null || true
exit "$rc"
