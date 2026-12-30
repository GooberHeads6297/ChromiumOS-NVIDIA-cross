#!/bin/sh
# Enable crosh shell, sudo, and a writable rootfs for the local desktop user.
set -eu

LOG=/mnt/stateful_partition/unencrypted/nvidia-crosh-sudo.log
mkdir -p /mnt/stateful_partition/unencrypted 2>/dev/null || true

log() {
  echo "[crosh-sudo] $*"
  echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) $*" >>"$LOG" 2>/dev/null || true
  logger -t crosh-sudo -- "$*" 2>/dev/null || true
}

mount -o remount,rw / 2>/dev/null || true
if [ -x /usr/sbin/nvidia-rw-rootfs ]; then
  /usr/sbin/nvidia-rw-rootfs >>"$LOG" 2>&1 || true
fi

# Wrap the crosh binary so `shell` is registered even if Chrome omits --dev.
if [ -x /usr/bin/crosh ] && [ ! -e /usr/bin/crosh.real ]; then
  if head -n 1 /usr/bin/crosh 2>/dev/null | grep -q '^#!'; then
    log "crosh already a wrapper"
  else
    mv /usr/bin/crosh /usr/bin/crosh.real
    log "moved ELF crosh to crosh.real"
  fi
fi
if [ -x /usr/share/chromiumos-nvidia-cross/crosh-wrapper.sh ]; then
  cp /usr/share/chromiumos-nvidia-cross/crosh-wrapper.sh /usr/bin/crosh
  chmod 755 /usr/bin/crosh
  chown root:root /usr/bin/crosh
  log "installed crosh --dev wrapper"
fi

# Passwordless sudo for chronos. Keep the packaged 95_cros_base rule as well.
if [ -f /usr/share/chromiumos-nvidia-cross/99-nvidia-crosh-sudo ]; then
  mkdir -p /etc/sudoers.d
  cp /usr/share/chromiumos-nvidia-cross/99-nvidia-crosh-sudo /etc/sudoers.d/99-nvidia-crosh-sudo
  chmod 0440 /etc/sudoers.d/99-nvidia-crosh-sudo
  chown root:root /etc/sudoers.d/99-nvidia-crosh-sudo
  log "installed sudoers drop-in"
fi

# Steam/X11 container lives on the STEAM partition, not Termina.
if [ -x /usr/sbin/nvidia-steam-mount ]; then
  /usr/sbin/nvidia-steam-mount >>"$LOG" 2>&1 || log "STEAM mount skipped"
fi
if [ -x /usr/sbin/setup-steam-container ]; then
  log "steam container helper present"
fi

cros_debug=$(crossystem cros_debug 2>/dev/null || echo unknown)
nnp=unknown
if [ -r /proc/1/status ]; then
  nnp=$(awk '/NoNewPrivs/ { print $2 }' /proc/1/status 2>/dev/null || echo unknown)
fi
log "cros_debug=${cros_debug} pid1_NoNewPrivs=${nnp}"
if command -v sudo >/dev/null 2>&1; then
  sudo -n -l -U chronos >>"$LOG" 2>&1 || log "sudo -l for chronos failed"
fi
log "done"
exit 0
