#!/bin/sh
# Start Steam, Terminal, or Minecraft when the launcher writes a request.
# Each action runs in the background so a live Steam session cannot block the
# next launcher click.
LOG=/mnt/stateful_partition/unencrypted/nvidia-steam.log
mkdir -p /run/nvidia-ash
chmod 0777 /run/nvidia-ash 2>/dev/null || true

launch_action() {
  action="$1"
  req="$2"
  if [ -f "$req" ]; then
    rm -f "$req"
    echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) [steam-launch-watch] ${action}" >>"$LOG" 2>/dev/null || true
    if [ -x /usr/sbin/setup-steam-container ]; then
      /usr/sbin/setup-steam-container "$action" >>"$LOG" 2>&1 &
    fi
  fi
}

while true; do
  launch_action steam /tmp/nvidia-launch-steam
  launch_action terminal /tmp/nvidia-launch-terminal
  launch_action minecraft /tmp/nvidia-launch-minecraft
  sleep 1
done
