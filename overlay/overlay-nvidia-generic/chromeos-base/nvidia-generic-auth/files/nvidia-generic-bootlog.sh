#!/bin/sh
# Always-on boot snapshot for host-side pull. Does not stop UI.
# Keep going if one probe fails; a blank-screen boot still needs a log.
# Take an early snapshot, then a later one after UI has had time to start.

STATE_UNENC=/mnt/stateful_partition/unencrypted
LOG="${STATE_UNENC}/nvidia-bootlog.log"

i=0
while [ "$i" -lt 60 ]; do
  [ -d "$STATE_UNENC" ] && break
  i=$((i + 1))
  sleep 1
done
[ -d "$STATE_UNENC" ] || exit 0

: >"$LOG" || exit 0
chmod 644 "$LOG" 2>/dev/null || true

log() {
  echo "$*" >>"$LOG" 2>/dev/null || true
}

run() {
  log "=== $* ==="
  # shellcheck disable=SC2086
  "$@" >>"$LOG" 2>&1 || log "(exit $?)"
}

snapshot() {
  tag=$1
  log "==== nvidia-generic bootlog ${tag} $(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date) ===="
  run cat /proc/cmdline
  run cat /proc/uptime
  run lsmod
  run ls -l /dev/dri /dev/nvidiactl /dev/nvidia0 /dev/fb0
  log "=== drm card drivers ==="
  for sys in /sys/class/drm/card[0-9] /sys/class/drm/card[0-9][0-9]; do
    [ -e "$sys/device/driver" ] || continue
    log "$(basename "$sys") driver=$(basename "$(readlink -f "$sys/device/driver" 2>/dev/null)") mode=$(stat -c %a /dev/dri/$(basename "$sys") 2>/dev/null)"
  done
  log "=== drm connectors ==="
  for c in /sys/class/drm/card*-*; do
    [ -e "$c/status" ] || continue
    log "$(basename "$c") status=$(cat "$c/status" 2>/dev/null) enabled=$(cat "$c/enabled" 2>/dev/null)"
  done
  log "=== vtconsole ==="
  for d in /sys/class/vtconsole/vtcon*; do
    [ -e "$d/name" ] || continue
    log "$(basename "$d") name=$(cat "$d/name" 2>/dev/null) bind=$(cat "$d/bind" 2>/dev/null)"
  done
  if command -v lspci >/dev/null 2>&1; then
    run lspci -nnk
  fi
  if command -v nvidia-smi >/dev/null 2>&1; then
    run nvidia-smi
  else
    log "nvidia-smi missing"
  fi
  if [ -r /sys/module/nvidia_drm/parameters/modeset ]; then
    log "nvidia_drm.modeset=$(cat /sys/module/nvidia_drm/parameters/modeset)"
  fi
  run ps -eo pid,user,stat,comm
  run dmesg
  if [ -f /var/log/messages ]; then
    log "=== messages tail ==="
    tail -n 160 /var/log/messages >>"$LOG" 2>&1 || true
  fi
  if [ -f /var/log/ui/ui.LATEST ]; then
    log "=== ui.LATEST tail ==="
    tail -n 200 /var/log/ui/ui.LATEST >>"$LOG" 2>&1 || true
    cp -f /var/log/ui/ui.LATEST "${STATE_UNENC}/nvidia-ui.LATEST" 2>/dev/null || true
  fi
  if [ -f /var/log/chrome/chrome ]; then
    log "=== chrome log tail ==="
    tail -n 250 /var/log/chrome/chrome >>"$LOG" 2>&1 || true
    cp -f /var/log/chrome/chrome "${STATE_UNENC}/nvidia-chrome.log" 2>/dev/null || true
  fi
  if [ -f /var/log/frecon/frecon.log ]; then
    log "=== frecon.log ==="
    cat /var/log/frecon/frecon.log >>"$LOG" 2>&1 || true
  fi
  if [ -f "${STATE_UNENC}/nvidia-gui-bringup.log" ]; then
    log "=== nvidia-gui-bringup.log ==="
    cat "${STATE_UNENC}/nvidia-gui-bringup.log" >>"$LOG" 2>&1 || true
  fi
  if [ -x /usr/sbin/nvidia-gbm-probe ]; then
    log "=== nvidia-gbm-probe ==="
    PYTHONUNBUFFERED=1 /usr/sbin/nvidia-gbm-probe >>"$LOG" 2>&1 || true
  elif [ -x /usr/sbin/nvidia-gbm-probe.py ]; then
    log "=== nvidia-gbm-probe ==="
    PYTHONUNBUFFERED=1 python3 -u /usr/sbin/nvidia-gbm-probe.py >>"$LOG" 2>&1 || true
  fi
  if [ -f /usr/lib64/libminigbm.so.1.0.0 ]; then
    if grep -aF nvidia-drm /usr/lib64/libminigbm.so.1.0.0 >/dev/null 2>&1; then
      log "libminigbm nvidia-drm backend PRESENT"
    else
      log "libminigbm nvidia-drm backend MISSING"
    fi
  fi
  log "=== libgbm layout ==="
  ls -l /usr/lib64/libgbm.so.1 /usr/lib64/libgbm-mesa.so.1 \
    /usr/lib64/libgbm-minigbm-compat.so /usr/lib64/gbm/nvidia-drm_gbm.so \
    /usr/lib64/libnvidia-allocator.so.1 >>"$LOG" 2>&1 || true
  log "nvidia-drm_gbm target=$(readlink -f /usr/lib64/gbm/nvidia-drm_gbm.so 2>/dev/null || true)"
  if [ -f /usr/local/tmp/gbm-compat.log ]; then
    log "=== gbm-compat.log ==="
    tail -n 200 /usr/local/tmp/gbm-compat.log >>"$LOG" 2>&1 || true
    cp -f /usr/local/tmp/gbm-compat.log "${STATE_UNENC}/nvidia-gbm-compat.log" 2>/dev/null || true
  fi
  if [ -f /usr/local/tmp/drm-addfb.log ]; then
    log "=== drm-addfb.log ==="
    tail -n 120 /usr/local/tmp/drm-addfb.log >>"$LOG" 2>&1 || true
    cp -f /usr/local/tmp/drm-addfb.log "${STATE_UNENC}/nvidia-drm-addfb.log" 2>/dev/null || true
  fi
  if [ -f /var/log/chrome/chrome ]; then
    log "=== chrome egl/gbm errors ==="
    grep -E "eglCreateImage|Gbm Device|GBM|EGL|scanout|CommitModeset|SchedulePageFlip|is_format" \
      /var/log/chrome/chrome | tail -n 80 >>"$LOG" 2>&1 || true
  fi
  if [ -f /var/log/cryptohomed.log ]; then
    log "=== cryptohomed.log tail ==="
    tail -n 80 /var/log/cryptohomed.log >>"$LOG" 2>&1 || true
    cp -f /var/log/cryptohomed.log "${STATE_UNENC}/nvidia-cryptohomed.log" 2>/dev/null || true
  elif [ -f "${STATE_UNENC}/nvidia-cryptohomed.log" ]; then
    log "=== nvidia-cryptohomed.log already on unencrypted STATE ==="
    tail -n 80 "${STATE_UNENC}/nvidia-cryptohomed.log" >>"$LOG" 2>&1 || true
  fi
  if [ -f "${STATE_UNENC}/local-account-setup.log" ]; then
    log "=== local-account-setup.log ==="
    cat "${STATE_UNENC}/local-account-setup.log" >>"$LOG" 2>&1 || true
  fi
  if [ -f "${STATE_UNENC}/disable-gaia.log" ]; then
    log "=== disable-gaia.log ==="
    cat "${STATE_UNENC}/disable-gaia.log" >>"$LOG" 2>&1 || true
  fi
  log "==== bootlog ${tag} end ===="
  sync
}

snapshot early
sleep 20
snapshot late
sleep 70
snapshot later
