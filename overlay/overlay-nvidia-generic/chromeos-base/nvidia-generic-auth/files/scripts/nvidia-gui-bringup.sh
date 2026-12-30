#!/bin/sh
# Every-boot GPU → Ash GUI path (persistent; no Ubuntu re-arm, no debug.sh).
#
# Runs on starting ui, so this script must finish. A blocked frecon write or a
# missing helper used to stall session_manager and leave the NVIDIA fbcon frame
# frozen on screen.
#
# Installed as /usr/sbin/nvidia-gui-bringup.

LOG=/mnt/stateful_partition/unencrypted/nvidia-gui-bringup.log
mkdir -p /mnt/stateful_partition/unencrypted /usr/local/tmp 2>/dev/null || true
: >"$LOG" 2>/dev/null || true
chmod 644 "$LOG" 2>/dev/null || true

log() {
  ts=$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo "?")
  echo "$ts $*" >>"$LOG" 2>/dev/null || true
  logger -t nvidia-gui-bringup -- "$*" 2>/dev/null || true
  sync "$LOG" 2>/dev/null || sync 2>/dev/null || true
}

# Never block UI on a stuck frecon pts/pipe.
write_frecon() {
  target=$1
  [ -e "$target" ] || return 0
  if command -v timeout >/dev/null 2>&1; then
    timeout 1 sh -c "printf '\033]drmdropmaster\a' > '$target'" 2>/dev/null || true
  else
    printf '\033]drmdropmaster\a' > "$target" 2>/dev/null || true
  fi
}

log "==== bringup start ===="

# --- 1. NVIDIA char nodes + DRI perms ---
if [ -x /usr/sbin/create-nvidia-nodes ]; then
  /usr/sbin/create-nvidia-nodes >>"$LOG" 2>&1 || true
elif [ -x /usr/sbin/scripts/create-nvidia-nodes.sh ]; then
  /usr/sbin/scripts/create-nvidia-nodes.sh >>"$LOG" 2>&1 || true
fi
log "nodes done"

# DRM card numbers move between boots. Find NVIDIA by driver name.
nvidia_card=""
find_nvidia_card() {
  nvidia_card=""
  for sys in /sys/class/drm/card[0-9] /sys/class/drm/card[0-9][0-9]; do
    [ -e "$sys/device/driver" ] || continue
    drv=$(basename "$(readlink -f "$sys/device/driver" 2>/dev/null)" 2>/dev/null || true)
    case "$drv" in
      nvidia|nvidia-drm)
        nvidia_card="/dev/dri/$(basename "$sys")"
        return 0
        ;;
    esac
  done
  return 1
}

i=0
while [ "$i" -lt 15 ]; do
  find_nvidia_card && [ -e "$nvidia_card" ] && break
  i=$((i + 1))
  sleep 1
done
log "nvidia card=${nvidia_card:-missing} present=$([ -n "$nvidia_card" ] && [ -e "$nvidia_card" ] && echo yes || echo no) wait=${i}s"

# Drop frecon master without unbinding fbcon yet. Keep the high-res console
# until Ash is actually about to start.
write_frecon /run/frecon/current
write_frecon /run/frecon/vt0
write_frecon /run/frecon/vt1
for target in /run/frecon/vt*; do
  write_frecon "$target"
done
log "frecon drop-master attempted pids=$(pgrep -x frecon 2>/dev/null | tr '\n' ' ')"

for n in /dev/nvidiactl /dev/nvidia0 /dev/nvidia-modeset /dev/nvidia-uvm \
         /dev/nvidia-uvm-tools; do
  [ -e "$n" ] || continue
  chmod 0666 "$n" 2>/dev/null || true
done
# Chrome prefers amdgpu over nvidia-drm, so an open amdgpu card becomes the
# primary KMS device even when the monitor is on the RTX. Hide amdgpu card
# nodes only; leave renderD* open for GPU enumeration.
for node in /dev/dri/card[0-9]* /dev/dri/renderD*; do
  [ -e "$node" ] || continue
  chmod 0666 "$node" 2>/dev/null || true
done
for sys in /sys/class/drm/card[0-9] /sys/class/drm/card[0-9][0-9]; do
  [ -e "$sys/device/driver" ] || continue
  drv=$(basename "$(readlink -f "$sys/device/driver" 2>/dev/null)" 2>/dev/null || true)
  [ "$drv" = "amdgpu" ] || continue
  card="/dev/dri/$(basename "$sys")"
  [ -e "$card" ] || continue
  chmod 000 "$card" 2>/dev/null || true
  log "hid amdgpu modeset node $card so Ash uses ${nvidia_card:-nvidia}"
done
log "drm perms set"

: > /usr/local/tmp/drm-addfb.log 2>/dev/null || true
: > /usr/local/tmp/gbm-compat.log 2>/dev/null || true
chmod 666 /usr/local/tmp/drm-addfb.log /usr/local/tmp/gbm-compat.log 2>/dev/null || true
mkdir -p /usr/lib64/gbm 2>/dev/null || true

if [ ! -x /usr/sbin/chrome-nvidia-egl ]; then
  log "WARN missing /usr/sbin/chrome-nvidia-egl"
fi
if [ ! -f /etc/init/ui.override ] ||
   ! grep -qF 'chrome-nvidia-egl' /etc/init/ui.override 2>/dev/null; then
  mount -o remount,rw / 2>/dev/null || true
  printf '%s\n' 'env CHROME_COMMAND_FLAG="--chrome-command=/usr/sbin/chrome-nvidia-egl"' \
    > /etc/init/ui.override 2>/dev/null || true
  log "wrote /etc/init/ui.override"
fi

# Optional helpers. Missing binaries must not stop UI.
if [ -n "$nvidia_card" ] && [ -x /usr/sbin/drm-take-master ]; then
  timeout 2 /usr/sbin/drm-take-master "$nvidia_card" >>"$LOG" 2>&1 || true
elif [ -n "$nvidia_card" ] && [ -x /usr/local/sbin/drm-take-master ]; then
  timeout 2 /usr/local/sbin/drm-take-master "$nvidia_card" >>"$LOG" 2>&1 || true
else
  log "drm-take-master not installed or nvidia card missing"
fi

# Kill frecon so Ash can become DRM master. VT2 goes away after this.
if pgrep -x frecon >/dev/null 2>&1; then
  log "killing frecon for Ash DRM master"
  kill -CONT $(pgrep -x frecon) 2>/dev/null || true
  kill -TERM $(pgrep -x frecon) 2>/dev/null || true
  sleep 0.3 2>/dev/null || sleep 1
  kill -KILL $(pgrep -x frecon) 2>/dev/null || true
fi
log "frecon left: $(pgrep -x frecon 2>/dev/null | tr '\n' ' ')"

# Unbind framebuffer console only now that UI is about to start.
unbound=0
for d in /sys/class/vtconsole/vtcon*; do
  [ -e "$d/name" ] || continue
  name=$(cat "$d/name" 2>/dev/null || true)
  case "$name" in
    *frame\ buffer*|*framebuffer*)
      echo 0 > "$d/bind" 2>/dev/null && unbound=$((unbound + 1)) || true
      ;;
  esac
done
log "unbound ${unbound} framebuffer vtconsole(s)"

log "==== bringup done — ui may start ===="
exit 0
