#!/bin/bash
# steam/container/setup-steam-container.sh -- Steam + Proton with native NVIDIA Vulkan.
#
# Run this ON the ChromiumOS device. Two preconditions, both enforced at runtime:
#
#   1. ChromiumOS must be INSTALLED TO AN INTERNAL DISK. Not running from the USB stick.
#   2. The Stage 3 gate must pass on that installed system.
#
# This is a host Debian container with direct /dev/nvidia* access. Termina/Crostini
# is not used: virtio-gpu + venus would sit between Proton and the GPU.
#
# The NVIDIA userspace inside the container must match the host kernel module.
# Host libraries are bind-mounted when present; the prebuilt rootfs also carries
# the matching 595.91.07 64-bit and 32-bit userspace.
#
# Steam is shown as a window on the existing ChromeOS desktop. Sommelier
# connects to the Ash Wayland socket and Xwayland serves Steam. The helper
# keeps ui running and does not start a DRM Xorg.
# The container is entered with pivot_root, because a chroot makes the kernel
# reject the user namespaces Steam requires.
#
# Usage:
#   ./setup-steam-container.sh create
#   ./setup-steam-container.sh enter
#   ./setup-steam-container.sh steam
#   ./setup-steam-container.sh terminal
#   ./setup-steam-container.sh protonup
#   ./setup-steam-container.sh minecraft
#   ./setup-steam-container.sh install-app <package.deb>
#   ./setup-steam-container.sh verify
#   ./setup-steam-container.sh destroy

set -uo pipefail

log()  { printf '[steam-container] %s\n' "$*" >&2; }
die()  { printf '[steam-container] ERROR %s\n' "$*" >&2; exit 1; }

STATE_LOG_DIR=/mnt/stateful_partition/unencrypted

copy_if_present() {
    local src="$1" dest="$2"
    if [ -f "$src" ]; then
        cp -f "$src" "$dest" 2>/dev/null || true
    fi
}

persist_launch_logs() {
    # Container /tmp is gone after reboot. Keep the last launch's Xwayland,
    # GPU, and command logs on STATE so the next diagnosis can name the failure.
    mkdir -p "$STATE_LOG_DIR" 2>/dev/null || return 0
    if [ -f "${ROOTFS}/tmp/xwayland-steam.log" ]; then
        cp -f "${ROOTFS}/tmp/xwayland-steam.log" \
            "${STATE_LOG_DIR}/nvidia-xwayland-steam.log" 2>/dev/null || true
        log "Xwayland log:"
        cat "${ROOTFS}/tmp/xwayland-steam.log" || true
    fi
    local steam_logs=""
    for cand in \
        "${ROOTFS}/home/steam/.local/share/Steam/logs" \
        "${ROOTFS}/home/steam/.steam/steam/logs"; do
        if [ -d "$cand" ]; then
            steam_logs="$cand"
            break
        fi
    done
    if [ -n "$steam_logs" ]; then
        copy_if_present "${steam_logs}/webhelper_gpu.txt" \
            "${STATE_LOG_DIR}/nvidia-steam-gpu.txt"
        copy_if_present "${steam_logs}/webhelper.txt" \
            "${STATE_LOG_DIR}/nvidia-steam-webhelper.txt"
        copy_if_present "${steam_logs}/console-linux.txt" \
            "${STATE_LOG_DIR}/nvidia-steam-console.txt"
        copy_if_present "${steam_logs}/updateui_child.txt" \
            "${STATE_LOG_DIR}/nvidia-steam-updateui.txt"
    fi
    copy_if_present /usr/local/tmp/gbm-compat.log \
        "${STATE_LOG_DIR}/nvidia-gbm-compat.log"
    copy_if_present "${ROOTFS}/home/steam/.local/share/nvidia-audio.log" \
        "${STATE_LOG_DIR}/nvidia-audio.log"
    copy_if_present "${ROOTFS}/tmp/pulse-steam.log" \
        "${STATE_LOG_DIR}/nvidia-pulse.log"
    copy_if_present /usr/local/tmp/drm-addfb.log \
        "${STATE_LOG_DIR}/nvidia-drm-addfb.log"
    if [ -f "${STATE_LOG_DIR}/nvidia-steam.log" ]; then
        tail -n 200 "${STATE_LOG_DIR}/nvidia-steam.log" \
            > "${STATE_LOG_DIR}/nvidia-steam-launch-tail.log" 2>/dev/null || true
    fi
    log "persisted launch logs under ${STATE_LOG_DIR}"
}

if command -v getenforce >/dev/null 2>&1 && [ "$(getenforce 2>/dev/null || true)" = "Enforcing" ]; then
    setenforce 0 2>/dev/null || log "setenforce 0 failed"
fi
if [ -x /usr/sbin/nvidia-steam-mount ]; then
    /usr/sbin/nvidia-steam-mount || true
fi
if [ -z "${CONTAINER_ROOT:-}" ]; then
    if findmnt -n /mnt/steam >/dev/null 2>&1; then
        CONTAINER_ROOT=/mnt/steam/steam-container
    else
        die "STEAM partition is not mounted. Termina is not used; Steam lives on /mnt/steam."
    fi
fi
ROOTFS="${CONTAINER_ROOT}/rootfs"
DEBIAN_SUITE="${DEBIAN_SUITE:-bookworm}"
DEBIAN_MIRROR="${DEBIAN_MIRROR:-https://deb.debian.org/debian}"
NVIDIA_VERSION="${NVIDIA_VERSION:-595.91.07}"
STEAM_DISPLAY="${STEAM_DISPLAY:-:0}"
XORG_PIDFILE=/tmp/nvidia-steam-xorg.pid

[ "$(id -u)" -eq 0 ] || die "must run as root"

ACTION="${1:-}"
[ -n "$ACTION" ] || die "usage: $0 {create|enter|steam|terminal|protonup|minecraft|install-app|verify|destroy}"
shift || true

host_nvidia_libs() {
    cat <<EOF
libnvidia-glcore.so.${NVIDIA_VERSION}
libEGL_nvidia.so.${NVIDIA_VERSION}
libGLX_nvidia.so.${NVIDIA_VERSION}
libnvidia-allocator.so.${NVIDIA_VERSION}
libcuda.so.${NVIDIA_VERSION}
libnvidia-ml.so.${NVIDIA_VERSION}
libnvidia-tls.so.${NVIDIA_VERSION}
libnvidia-glsi.so.${NVIDIA_VERSION}
libnvidia-eglcore.so.${NVIDIA_VERSION}
libnvidia-gpucomp.so.${NVIDIA_VERSION}
libnvidia-ptxjitcompiler.so.${NVIDIA_VERSION}
libnvidia-cfg.so.1
EOF
}

verify_host() {
    [ -e /dev/nvidia0 ] || die "no /dev/nvidia0 on the host; Stage 2 has not passed"
    command -v nvidia-smi >/dev/null 2>&1 || die "nvidia-smi missing on the host"

    local hv
    hv="$(nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>/dev/null | tr -d ' ')"
    [ -n "$hv" ] || die "cannot read the host driver version"
    if [ "$hv" != "$NVIDIA_VERSION" ]; then
        die "host driver is ${hv} but this script targets ${NVIDIA_VERSION}."
    fi
    log "host driver ${hv} confirmed"
}

rootfs_ready() {
    [ -x "${ROOTFS}/bin/bash" ] && [ -x "${ROOTFS}/usr/bin/vulkaninfo" ] && \
        [ -x "${ROOTFS}/usr/local/bin/sommelier" ] && [ -x "${ROOTFS}/usr/bin/Xwayland" ]
}

enable_userns() {
    if [ -w /proc/sys/kernel/unprivileged_userns_clone ]; then
        echo 1 > /proc/sys/kernel/unprivileged_userns_clone || true
    fi
    if [ -w /proc/sys/user/max_user_namespaces ]; then
        local max
        max="$(cat /proc/sys/user/max_user_namespaces 2>/dev/null || echo 0)"
        if [ "${max:-0}" -lt 100 ]; then
            echo 15000 > /proc/sys/user/max_user_namespaces || true
        fi
    fi
    log "userns clone=$(cat /proc/sys/kernel/unprivileged_userns_clone 2>/dev/null || echo missing) max=$(cat /proc/sys/user/max_user_namespaces 2>/dev/null || echo missing)"
}

nvidia_wine_dll_dir() {
    if [ -f "${ROOTFS}/usr/lib/x86_64-linux-gnu/nvidia/nvidia/wine/nvngx.dll" ]; then
        echo /usr/lib/x86_64-linux-gnu/nvidia/nvidia/wine
        return 0
    fi
    if [ -f "${ROOTFS}/usr/lib/x86_64-linux-gnu/nvidia/wine/nvngx.dll" ]; then
        echo /usr/lib/x86_64-linux-gnu/nvidia/wine
        return 0
    fi
    return 1
}

prepare_nvidia_gbm() {
    local libdir="${ROOTFS}/usr/lib/x86_64-linux-gnu"
    mkdir -p "${libdir}/gbm" \
        "${ROOTFS}/usr/share/egl/egl_external_platform.d" \
        "${ROOTFS}/usr/share/glvnd/egl_vendor.d"
    if [ -e "${libdir}/nvidia/libnvidia-allocator.so.1" ]; then
        ln -sfn ../nvidia/libnvidia-allocator.so.1 "${libdir}/gbm/nvidia-drm_gbm.so"
    fi
}

prepare_nvidia_ngx() {
    local wine_dir pfx
    wine_dir="$(nvidia_wine_dll_dir)" || {
        log "NVIDIA Wine NGX files are missing; DLSS and Reflex stay unavailable"
        return 0
    }
    mkdir -p "${ROOTFS}/usr/share/nvidia/ngx"
    chown -R 1000:1000 "${ROOTFS}/usr/share/nvidia/ngx" 2>/dev/null || true
    # Existing prefixes were created before nvngx.dll was installed. Copy the
    # NGX core in now so the next game launch does not depend on a prefix rebuild.
    for pfx in "${ROOTFS}/home/steam/.local/share/Steam/steamapps/compatdata/"*/pfx; do
        [ -d "${pfx}/drive_c/windows/system32" ] || continue
        local dll
        for dll in nvngx.dll _nvngx.dll nvngx_dlssg.dll; do
            if [ -f "${ROOTFS}${wine_dir}/${dll}" ]; then
                cp -f "${ROOTFS}${wine_dir}/${dll}" "${pfx}/drive_c/windows/system32/${dll}"
            fi
        done
        chown -R 1000:1000 "${pfx}/drive_c/windows/system32/nvngx.dll" \
            "${pfx}/drive_c/windows/system32/_nvngx.dll" \
            "${pfx}/drive_c/windows/system32/nvngx_dlssg.dll" 2>/dev/null || true
    done
    log "NVIDIA Wine NGX directory ${wine_dir}"
}

prepare_audio() {
    local mod src
    for mod in snd_hda_intel snd_hda_codec_hdmi snd_hda_codec_realtek snd_usb_audio; do
        modprobe "$mod" 2>/dev/null || true
    done
    if [ -d /dev/snd ]; then
        chgrp -R audio /dev/snd 2>/dev/null || true
        chmod -R g+rw /dev/snd 2>/dev/null || true
        log "host sound devices: $(ls /dev/snd | tr '\n' ' ')"
    else
        log "WARNING /dev/snd is missing; games will have no audio output"
    fi

    # Ash plays through CRAS, and CRAS keeps the hardware devices open.
    # Steam and Proton reach that same output and microphone through the
    # CRAS ALSA plugin. Direct /dev/snd access fails with "cannot find card".
    mkdir -p "${ROOTFS}/usr/lib/x86_64-linux-gnu/alsa-lib" \
             "${ROOTFS}/usr/lib/i386-linux-gnu/alsa-lib" \
             "${ROOTFS}/usr/share/alsa/alsa.conf.d" \
             "${ROOTFS}/etc/pulse" \
             "${ROOTFS}/home/steam/.config/pulse"
    # Host libcras is built against ChromeOS glibc and needs GLIBC_2.38.
    # The Debian container is older, so keep a library built for that rootfs.
    if [ ! -f "${ROOTFS}/usr/lib/x86_64-linux-gnu/alsa-lib/libasound_module_pcm_cras.so" ]; then
        for src in /usr/lib64/libcras.so /usr/lib64/libcras.so.0 /usr/lib64/libcras.so.0.0.0; do
            [ -e "$src" ] || continue
            cp -a "$src" "${ROOTFS}/usr/lib/x86_64-linux-gnu/"
        done
        for src in /usr/lib64/alsa-lib/libasound_module_pcm_cras.so \
                   /usr/lib64/alsa-lib/libasound_module_ctl_cras.so; do
            [ -f "$src" ] || continue
            cp -f "$src" "${ROOTFS}/usr/lib/x86_64-linux-gnu/alsa-lib/"
        done
    fi
    if [ -f /usr/share/chromiumos-nvidia-cross/libasound_module_pcm_cras32.so ]; then
        cp -f /usr/share/chromiumos-nvidia-cross/libasound_module_pcm_cras32.so \
            "${ROOTFS}/usr/lib/i386-linux-gnu/alsa-lib/libasound_module_pcm_cras.so"
        cp -f /usr/share/chromiumos-nvidia-cross/libasound_module_ctl_cras32.so \
            "${ROOTFS}/usr/lib/i386-linux-gnu/alsa-lib/libasound_module_ctl_cras.so"
        cp -a /usr/share/chromiumos-nvidia-cross/libcras32.so* \
            "${ROOTFS}/usr/lib/i386-linux-gnu/" 2>/dev/null || true
    fi
    cat > "${ROOTFS}/etc/asound.conf" <<'EOF'
pcm.!default {
    type cras
    hint.show on
    hint.description "ChromeOS audio"
}
ctl.!default {
    type cras
}
pcm.cras {
    type cras
    hint.show on
    hint.description "ChromeOS audio"
}
ctl.cras {
    type cras
}
EOF
    cat > "${ROOTFS}/home/steam/.config/pulse/default.pa" <<'EOF'
# Start on a null sink so a stuck CRAS open cannot freeze Steam or a game.
# steam-launch moves the default to CRAS only after that device opens.
load-module module-native-protocol-unix auth-anonymous=1
load-module module-null-sink sink_name=fallback sink_properties=device.description=Fallback
set-default-sink fallback
EOF
    chown -R 1000:1000 "${ROOTFS}/home/steam/.config" 2>/dev/null || true
    if [ ! -x "${ROOTFS}/usr/bin/pulseaudio" ]; then
        log "installing PulseAudio so Proton can open ChromeOS audio"
        container_exec /bin/bash -c '
            export DEBIAN_FRONTEND=noninteractive
            apt-get update
            apt-get install -y --no-install-recommends pulseaudio pulseaudio-utils libasound2-plugins libasound2-plugins:i386
        ' || log "WARNING PulseAudio install failed; Wine will try ALSA CRAS directly"
    fi
    if [ -f "${ROOTFS}/usr/lib/x86_64-linux-gnu/alsa-lib/libasound_module_pcm_cras.so" ]; then
        log "CRAS audio bridge ready"
    else
        log "WARNING CRAS ALSA plugin is missing; Steam will have no sound"
    fi
    install -m 0755 /usr/share/chromiumos-nvidia-cross/steam-launch.sh \
        "${ROOTFS}/usr/local/bin/steam-launch" 2>/dev/null || true
    if [ -f /usr/share/chromiumos-nvidia-cross/overlay-app-launch.sh ]; then
        install -m 0755 /usr/share/chromiumos-nvidia-cross/overlay-app-launch.sh \
            "${ROOTFS}/usr/local/bin/overlay-app-launch"
    fi
    if [ -f /usr/share/chromiumos-nvidia-cross/minecraft-launch.sh ]; then
        install -m 0755 /usr/share/chromiumos-nvidia-cross/minecraft-launch.sh \
            "${ROOTFS}/usr/local/bin/minecraft-launch"
    fi
    rm -f "${ROOTFS}/usr/local/bin/sober-launch"
    if [ -f /usr/share/chromiumos-nvidia-cross/nvidia-xdg-open.sh ]; then
        install -m 0755 /usr/share/chromiumos-nvidia-cross/nvidia-xdg-open.sh \
            "${ROOTFS}/usr/local/bin/xdg-open"
        install -m 0755 /usr/share/chromiumos-nvidia-cross/nvidia-xdg-open.sh \
            "${ROOTFS}/usr/bin/xdg-open"
    fi
}

prepare_overlay_runtime() {
    # Keep bwrap unprivileged. A setuid bwrap runs with real uid 1000, and
    # ChromeOS SafeSetID restricts uid 1000, so the uid-map write fails.
    # The Steam sandbox tmpfs mount is allowed by the nvidia-generic kernel.
    if [ -x "${ROOTFS}/usr/bin/bwrap" ]; then
        chmod 0755 "${ROOTFS}/usr/bin/bwrap" || true
    fi
    cat > "${ROOTFS}/usr/local/bin/Xwayland-steam" <<'EOF'
#!/bin/sh
# Sommelier does not pass an Xauthority cookie, so Xwayland must accept
# local clients without one.
# Glamor has to load NVIDIA EGL/GBM. Sommelier itself stays on the default
# library path so its Wayland connection to Ash is unchanged.
if [ "${NVIDIA_XWAYLAND_GLAMOR:-0}" = "1" ]; then
    export LD_LIBRARY_PATH="/usr/lib/x86_64-linux-gnu/nvidia:/usr/lib/i386-linux-gnu/nvidia${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    export GBM_BACKENDS_PATH=/usr/lib/x86_64-linux-gnu/gbm
    export __EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/10_nvidia.json
fi
rm -f /tmp/xwayland-steam.log
exec /usr/bin/Xwayland -ac -verbose 3 "$@" >>/tmp/xwayland-steam.log 2>&1
EOF
    chmod 0755 "${ROOTFS}/usr/local/bin/Xwayland-steam"
    if [ -f /usr/share/chromiumos-nvidia-cross/nvidia-gl-select.c ]; then
        mkdir -p "${ROOTFS}/usr/local/lib" "${ROOTFS}/usr/share/glvnd/egl_vendor.d"
        if command -v gcc >/dev/null 2>&1; then
            gcc -shared -fPIC -O2 -o "${ROOTFS}/usr/local/lib/libnvidia-gl-select.so" \
                /usr/share/chromiumos-nvidia-cross/nvidia-gl-select.c -ldl || true
        elif [ -x "${ROOTFS}/usr/bin/gcc" ]; then
            mkdir -p "${ROOTFS}/usr/local/src"
            cp -f /usr/share/chromiumos-nvidia-cross/nvidia-gl-select.c \
                "${ROOTFS}/usr/local/src/nvidia-gl-select.c"
            container_exec /usr/bin/gcc -shared -fPIC -O2 \
                -o /usr/local/lib/libnvidia-gl-select.so \
                /usr/local/src/nvidia-gl-select.c -ldl || true
        fi
        if [ -f /usr/share/chromiumos-nvidia-cross/libnvidia-gl-select.so ]; then
            cp -f /usr/share/chromiumos-nvidia-cross/libnvidia-gl-select.so \
                "${ROOTFS}/usr/local/lib/libnvidia-gl-select.so"
        fi
        if [ -f /usr/share/chromiumos-nvidia-cross/00_nvidia_select.json ]; then
            cp -f /usr/share/chromiumos-nvidia-cross/00_nvidia_select.json \
                "${ROOTFS}/usr/share/glvnd/egl_vendor.d/00_nvidia_select.json"
        fi
    fi
}

userns_ok() {
    log "host unshare user: $(unshare --user --map-root-user /bin/true >/dev/null 2>&1 && echo ok || echo failed)"
    container_exec /bin/sh -c '
        steam_uid=$(id -u steam)
        steam_gid=$(id -g steam)
        if command -v runuser >/dev/null 2>&1; then
            runuser -u steam -- unshare --user --map-root-user /bin/true &&
            runuser -u steam -- bwrap --unshare-user --uid "$steam_uid" --gid "$steam_gid" --ro-bind / / --dev /dev --proc /proc --tmpfs /tmp /bin/true
        else
            su -s /bin/sh steam -c "unshare --user --map-root-user /bin/true && bwrap --unshare-user --uid $steam_uid --gid $steam_gid --ro-bind / / --dev /dev --proc /proc --tmpfs /tmp /bin/true"
        fi
    '
}

find_wayland_socket() {
    local sock
    for sock in /run/chrome/wayland-0 /var/run/chrome/wayland-0; do
        if [ -S "$sock" ]; then
            echo "$sock"
            return 0
        fi
    done
    sock="$(find /run /var/run -name 'wayland-0' -type s 2>/dev/null | head -1)"
    if [ -n "$sock" ] && [ -S "$sock" ]; then
        echo "$sock"
        return 0
    fi
    return 1
}

bind_wayland_socket() {
    local sock=$1
    local dir
    dir="$(dirname "$sock")"
    mkdir -p "${ROOTFS}${dir}"
    if ! mountpoint -q "${ROOTFS}${dir}"; then
        mount --bind "$dir" "${ROOTFS}${dir}" || return 1
    fi
    [ -S "${ROOTFS}${sock}" ]
}

nvidia_render_node() {
    local node vendor
    for node in /dev/dri/renderD*; do
        [ -e "$node" ] || continue
        vendor="$(cat "/sys/class/drm/$(basename "$node")/device/vendor" 2>/dev/null || true)"
        if [ "$vendor" = "0x10de" ]; then
            echo "$node"
            return 0
        fi
    done
    echo /dev/dri/renderD128
}

ensure_desktop() {
    if ! status ui 2>/dev/null | grep -q start/running; then
        log "starting ui so Steam can overlay the ChromeOS desktop"
        start ui || true
    fi
    local i
    for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
        if find_wayland_socket >/dev/null; then
            return 0
        fi
        sleep 1
    done
    return 1
}

do_create() {
    assert_installed_not_usb
    verify_host
    mkdir -p "$CONTAINER_ROOT"

    if rootfs_ready; then
        log "rootfs already present at ${ROOTFS}"
        return 0
    fi

    if [ -f "${CONTAINER_ROOT}/steam-rootfs.tar" ]; then
        log "extracting ${CONTAINER_ROOT}/steam-rootfs.tar"
        mkdir -p "$ROOTFS"
        tar -C "$ROOTFS" -xf "${CONTAINER_ROOT}/steam-rootfs.tar" || die "extract failed"
        rootfs_ready || die "extracted rootfs is incomplete"
        return 0
    fi

    command -v debootstrap >/dev/null 2>&1 || \
        die "no prebuilt rootfs and debootstrap is not on this ChromeOS host.
       Build it on Ubuntu with tools/build-steam-rootfs.sh and copy it to ${CONTAINER_ROOT}."

    mkdir -p "$ROOTFS"
    log "bootstrapping Debian ${DEBIAN_SUITE}"
    debootstrap --arch=amd64 --include=ca-certificates,curl,locales \
        "$DEBIAN_SUITE" "$ROOTFS" "$DEBIAN_MIRROR" || die "debootstrap failed"

    log "installing Steam/X11 dependencies"
    chroot "$ROOTFS" /bin/bash -euo pipefail <<'CHROOT'
export DEBIAN_FRONTEND=noninteractive
dpkg --add-architecture i386
apt-get update
apt-get install -y --no-install-recommends \
    libc6:i386 libstdc++6:i386 \
    libgl1:i386 libgl1 libegl1:i386 libegl1 libglx0:i386 libglx0 \
    libvulkan1:i386 libvulkan1 \
    libx11-6:i386 libxext6:i386 libxrandr2:i386 libxinerama1:i386 \
    libxcursor1:i386 libxi6:i386 libxfixes3:i386 \
    libasound2:i386 libpulse0:i386 \
    libdbus-1-3:i386 libnm0 \
    vulkan-tools mesa-utils x11-utils \
    xserver-xorg-core xserver-xorg-input-libinput xinit \
    xz-utils zenity
apt-get clean
CHROOT
    [ $? -eq 0 ] || die "container package setup failed"

    mkdir -p "${ROOTFS}/usr/lib/x86_64-linux-gnu/nvidia"
    mkdir -p "${ROOTFS}/usr/lib/i386-linux-gnu/nvidia"
    mkdir -p "${ROOTFS}/usr/share/vulkan/icd.d"
    mkdir -p "${ROOTFS}/opt/steam"

    install -m 0755 "$(dirname "$0")/steam-launch.sh" "${ROOTFS}/usr/local/bin/steam-launch" 2>/dev/null \
        || install -m 0755 /usr/share/chromiumos-nvidia-cross/steam-launch.sh \
            "${ROOTFS}/usr/local/bin/steam-launch" 2>/dev/null \
        || log "note: steam-launch.sh not copied"

    log "rootfs ready at ${ROOTFS}"
}

setup_mounts() {
    local m
    for m in proc sys dev dev/pts tmp run; do
        mkdir -p "${ROOTFS}/${m}"
    done

    mountpoint -q "${ROOTFS}/proc" || mount -t proc proc "${ROOTFS}/proc"
    mountpoint -q "${ROOTFS}/sys"  || mount -t sysfs sys "${ROOTFS}/sys"
    if ! mountpoint -q "${ROOTFS}/dev"; then
        mount --rbind /dev "${ROOTFS}/dev"
        mount --make-rslave "${ROOTFS}/dev" 2>/dev/null || true
    fi
    mountpoint -q "${ROOTFS}/tmp"  || mount -t tmpfs tmpfs "${ROOTFS}/tmp"
    mountpoint -q "${ROOTFS}/run"  || mount -t tmpfs tmpfs "${ROOTFS}/run"
    mkdir -p /run/nvidia-ash "${ROOTFS}/run/nvidia-ash"
    chmod 0777 /run/nvidia-ash 2>/dev/null || true
    mountpoint -q "${ROOTFS}/run/nvidia-ash" || mount --bind /run/nvidia-ash "${ROOTFS}/run/nvidia-ash"
    # The container /run is a fresh tmpfs, so the host CRAS sockets have to
    # be bound in after that mount. Ash audio stays on CRAS; the container
    # only needs the sockets.
    if [ -d /run/cras ]; then
        mkdir -p /run/nvidia-ash "${ROOTFS}/run/nvidia-ash" "${ROOTFS}/run/cras"
        chmod 0777 /run/nvidia-ash 2>/dev/null || true
        mountpoint -q "${ROOTFS}/run/nvidia-ash" || mount --bind /run/nvidia-ash "${ROOTFS}/run/nvidia-ash"
        mountpoint -q "${ROOTFS}/run/cras" || mount --bind /run/cras "${ROOTFS}/run/cras"
        chmod a+rx /run/cras 2>/dev/null || true
        chmod a+rw /run/cras/.cras_socket /run/cras/.cras_playback /run/cras/.cras_capture 2>/dev/null || true
        chmod a+rw /run/cras/* 2>/dev/null || true
        log "bound CRAS sockets into the Steam container"
    else
        log "WARNING /run/cras is missing; Steam audio cannot reach Ash"
    fi

    if ! mountpoint -q "${ROOTFS}/proc" || ! mountpoint -q "${ROOTFS}/dev"; then
        log "container mounts failed"
        log "selinux=$(getenforce 2>/dev/null || echo unknown) id=$(id)"
        findmnt /mnt/steam || true
        dmesg 2>/dev/null | tail -n 30 || true
        return 1
    fi

    mkdir -p "${ROOTFS}/tmp/.X11-unix"
    if [ -d /tmp/.X11-unix ]; then
        mountpoint -q "${ROOTFS}/tmp/.X11-unix" || mount --bind /tmp/.X11-unix "${ROOTFS}/tmp/.X11-unix"
    fi

    # The prebuilt rootfs already carries matching 595.91.07 userspace.
    # Do not bind-mount host libs over those files: the container copies are
    # real objects plus relative symlinks, and a bind onto the symlink path
    # fails or turns the tree read-only.
    if [ ! -e "${ROOTFS}/usr/lib/x86_64-linux-gnu/nvidia/libGLX_nvidia.so.0" ]; then
        die "container NVIDIA userspace is missing from ${ROOTFS}"
    fi

    cp /etc/resolv.conf "${ROOTFS}/etc/resolv.conf" 2>/dev/null || true
}

teardown_mounts() {
    local m
    for m in $(awk '{print $2}' /proc/mounts | grep "^${ROOTFS}" | sort -r); do
        mount --make-rslave "$m" 2>/dev/null || true
        umount -R "$m" 2>/dev/null || umount -l "$m" 2>/dev/null || true
    done
}

host_tool() {
    local name=$1
    local candidate
    for candidate in "/usr/bin/${name}" "/bin/${name}" "/usr/sbin/${name}" "/sbin/${name}"; do
        if [ -x "$candidate" ]; then
            echo "$candidate"
            return 0
        fi
    done
    return 1
}

# Enter the Debian rootfs with pivot_root inside a private mount namespace.
# A plain chroot makes the kernel reject user namespaces with EPERM, which is
# why Steam and unshare failed even though CONFIG_USER_NS=y.
container_exec() {
    setup_mounts || die "could not mount proc/dev into the Steam container"
    local unshare_bin pivot_bin
    unshare_bin="$(host_tool unshare)" || die "host unshare is missing"
    pivot_bin="$(host_tool pivot_root)" || die "host pivot_root is missing"

    local -a env_args=(
        HOME=/root
        TERM="${TERM:-xterm}"
        XDG_RUNTIME_DIR=/tmp
        PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/local/games:/usr/games
        LD_LIBRARY_PATH=/usr/lib/x86_64-linux-gnu/nvidia:/usr/lib/i386-linux-gnu/nvidia
        VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/nvidia_icd.json
        __GLX_VENDOR_LIBRARY_NAME=nvidia
        __EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/10_nvidia.json
    )
    # Verify runs before a display exists. Only export DISPLAY when asked.
    if [ -n "${CONTAINER_DISPLAY:-}" ]; then
        env_args+=(DISPLAY="$CONTAINER_DISPLAY")
    fi

    "$unshare_bin" --mount --fork /bin/bash -c '
        set -euo pipefail
        rootfs=$1
        pivot_bin=$2
        shift 2
        mount --make-rprivate /
        # rbind keeps the proc/sys/dev mounts that were prepared on the rootfs.
        mount --rbind "$rootfs" "$rootfs"
        cd "$rootfs"
        mkdir -p .oldroot
        "$pivot_bin" . .oldroot
        cd /
        umount -l /.oldroot 2>/dev/null || true
        mountpoint -q /proc || mount -t proc proc /proc
        mountpoint -q /sys || mount -t sysfs sys /sys
        exec /usr/bin/env -i "$@"
    ' bash "$ROOTFS" "$pivot_bin" "${env_args[@]}" "$@"
    local rc=$?
    rmdir "${ROOTFS}/.oldroot" 2>/dev/null || true
    return "$rc"
}

vulkan_summary() {
    container_exec /bin/sh -c 'unset DISPLAY WAYLAND_DISPLAY; vulkaninfo --summary'
}

vulkan_uses_nvidia() {
    vulkan_summary 2>/dev/null | grep -qi nvidia
}

nvidia_drm_card() {
    local card
    for card in /sys/class/drm/card[0-9]*; do
        [ -e "$card/device/vendor" ] || continue
        if grep -qi 0x10de "$card/device/vendor" 2>/dev/null; then
            basename "$card"
            return 0
        fi
    done
    echo card1
}

x_socket_ready() {
    [ -S "${ROOTFS}/tmp/.X11-unix/X${STEAM_DISPLAY#:}" ] || \
        [ -S "/tmp/.X11-unix/X${STEAM_DISPLAY#:}" ]
}

start_xorg() {
    if x_socket_ready; then
        log "X11 already running on ${STEAM_DISPLAY}"
        return 0
    fi

    # Ash owns DRM master. Steam needs a real X server on the NVIDIA card.
    if status ui 2>/dev/null | grep -q start/running; then
        log "stopping ui so Xorg can take DRM master on NVIDIA"
        stop ui || true
        sleep 1
    fi

    local card
    card="$(nvidia_drm_card)"
    mkdir -p "${ROOTFS}/etc/X11"
    cat > "${ROOTFS}/etc/X11/xorg-nvidia.conf" <<EOF
Section "ServerFlags"
    Option "AutoAddDevices" "true"
EndSection

Section "Device"
    Identifier "NVIDIA"
    Driver "nvidia"
    Option "AllowEmptyInitialConfiguration" "true"
EndSection

Section "Screen"
    Identifier "Screen0"
    Device "NVIDIA"
EndSection

Section "ServerLayout"
    Identifier "Layout0"
    Screen "Screen0"
EndSection
EOF

    log "starting Xorg on ${STEAM_DISPLAY} using NVIDIA ${card}"
    setup_mounts
    chroot "$ROOTFS" /usr/bin/Xorg "${STEAM_DISPLAY}" \
        -config /etc/X11/xorg-nvidia.conf \
        -nolisten tcp \
        -noreset \
        -ac \
        vt1 >/tmp/nvidia-steam-xorg.log 2>&1 &
    echo $! > "$XORG_PIDFILE"

    local i
    for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
        if x_socket_ready; then
            log "Xorg is up on ${STEAM_DISPLAY}"
            return 0
        fi
        sleep 1
    done
    die "Xorg failed to start; see /tmp/nvidia-steam-xorg.log"
}

stop_xorg() {
    if [ -f "$XORG_PIDFILE" ]; then
        kill "$(cat "$XORG_PIDFILE")" 2>/dev/null || true
        rm -f "$XORG_PIDFILE"
    fi
    pkill -f "Xorg ${STEAM_DISPLAY}" 2>/dev/null || true
}

restore_ui() {
    stop_xorg
    pkill -f "/usr/local/bin/sommelier" 2>/dev/null || true
    teardown_mounts
    start ui 2>/dev/null || true
}

do_verify() {
    verify_host
    enable_userns
    rootfs_ready || die "no container at ${ROOTFS}; run '${0} create'"
    prepare_overlay_runtime
    prepare_nvidia_gbm
    prepare_nvidia_ngx
    prepare_audio

    log "checking the Vulkan path inside the container"
    local rc=0

    printf '\n--- nvidia-smi ---\n'
    container_exec /bin/sh -c 'command -v nvidia-smi >/dev/null && nvidia-smi --query-gpu=name,driver_version --format=csv,noheader || echo "(nvidia-smi missing)"'

    printf '\n--- vulkaninfo ---\n'
    if vulkan_summary | grep -iE "driverName|deviceName|apiVersion"; then
        :
    else
        printf 'vulkaninfo failed\n'; rc=1
    fi

    printf '\n--- NVIDIA ICD? ---\n'
    if vulkan_uses_nvidia; then
        printf 'OK   Vulkan is being served by the NVIDIA driver\n'
    else
        printf 'FAIL Vulkan is not using NVIDIA.\n'
        rc=1
    fi

    printf '\n--- user namespaces ---\n'
    if userns_ok; then
        printf 'OK   unprivileged user namespaces work for steam\n'
    else
        printf 'FAIL user namespaces are disabled; Steam cannot start\n'
        rc=1
    fi

    printf '\n--- overlay tools ---\n'
    if [ -x "${ROOTFS}/usr/local/bin/sommelier" ] && [ -x "${ROOTFS}/usr/bin/Xwayland" ]; then
        printf 'OK   sommelier and Xwayland are present\n'
    else
        printf 'FAIL sommelier or Xwayland is missing\n'
        rc=1
    fi

    printf '\n--- NVIDIA NGX ---\n'
    if nvidia_wine_dll_dir >/dev/null; then
        printf 'OK   nvngx.dll is installed for Proton\n'
    else
        printf 'FAIL nvngx.dll is missing; DLSS and Reflex cannot start\n'
        rc=1
    fi

    teardown_mounts
    printf '\n'
    if [ "$rc" -eq 0 ]; then
        log "Vulkan path verified. Next: ${0} steam"
    else
        log "Steam path NOT working; do not launch Steam yet."
    fi
    return "$rc"
}

assert_installed_not_usb() {
    local root_disk="" root_src

    if command -v rootdev >/dev/null 2>&1; then
        root_disk="$(basename "$(rootdev -s -d 2>/dev/null || true)")"
    fi
    if [ -z "$root_disk" ]; then
        root_src="$(findmnt -no SOURCE / 2>/dev/null || true)"
        [ -n "$root_src" ] && root_disk="$(lsblk -no PKNAME "$root_src" 2>/dev/null | head -1)"
    fi

    if [ -z "$root_disk" ]; then
        log "WARNING could not determine the root device; proceeding"
        return 0
    fi

    local removable
    removable="$(cat "/sys/block/${root_disk}/removable" 2>/dev/null || echo 0)"
    if [ "$removable" = "1" ]; then
        die "not installed to an internal disk yet"
    fi
    log "running from internal disk /dev/${root_disk} (removable=0)"
}

ensure_host_name() {
    local hosts="$1"
    local name="$2"
    local target="$hosts"
    [ -n "$name" ] || return 0
    if [ -L "$hosts" ]; then
        target="$(readlink -f "$hosts" 2>/dev/null || true)"
    fi
    [ -n "$target" ] && [ -f "$target" ] || return 0
    if ! grep -q "[[:space:]]$name\\([[:space:]]\\|$\\)" "$target"; then
        printf '127.0.0.1 %s\n' "$name" >>"$target" 2>/dev/null || true
    fi
}

ensure_static_hostname() {
    # Steam stores WM_CLIENT_MACHINE from the hostname. Hovering Store,
    # Library, or Community creates short-lived windows, and an unresolved
    # name stalls the desktop for the DNS timeout.
    local name
    name="$(hostname 2>/dev/null || true)"
    if [ -z "$name" ] || [ "$name" = "(none)" ] || [ "$name" = "localhost" ]; then
        name=chromeos-nvidia
        hostname "$name" 2>/dev/null || true
    fi
    mount -o remount,rw / 2>/dev/null || true
    ensure_host_name /etc/hosts.d/hosts "$name"
    ensure_host_name /etc/hosts.d/hosts chromeos-nvidia
    ensure_host_name /etc/hosts "$name"
    ensure_host_name /etc/hosts chromeos-nvidia
    ensure_host_name "${ROOTFS}/etc/hosts" "$name"
    ensure_host_name "${ROOTFS}/etc/hosts" chromeos-nvidia
    ensure_host_name "${ROOTFS}/etc/hosts" localhost
    printf '%s\n' "$name" >"${ROOTFS}/etc/hostname" 2>/dev/null || true
    log "hostname ${name}"
}

do_steam() {
    stop_overlay_session
    assert_installed_not_usb
    verify_host
    enable_userns
    ensure_static_hostname
    rootfs_ready || die "no container at ${ROOTFS}; run '${0} create'"
    prepare_overlay_runtime
    prepare_nvidia_gbm
    prepare_nvidia_ngx
    prepare_audio

    if ! status gpu-guard 2>/dev/null | grep -q running; then
        log "starting gpu-guard"
        start gpu-guard 2>/dev/null || log "WARNING gpu-guard did not start"
    fi

    ensure_desktop || die "ChromeOS Wayland socket not found; log in to the desktop first"

    if ! vulkan_uses_nvidia; then
        teardown_mounts
        die "Vulkan is not using NVIDIA; leaving the desktop session running"
    fi

    if ! userns_ok; then
        teardown_mounts
        die "user namespaces are disabled; Steam cannot start"
    fi

    { [ -x "${ROOTFS}/opt/steam/steam" ] || [ -x "${ROOTFS}/opt/steam/steam.sh" ]; } || {
        log "Steam not installed in the container yet; fetching the bootstrap"
        container_exec /bin/sh -c '
            mkdir -p /opt/steam && cd /opt/steam &&
            curl -fL https://repo.steampowered.com/steam/archive/stable/steam_latest.tar.gz | tar xz --strip-components=1
            [ -e /opt/steam/steam.sh ] || ln -sfn steam /opt/steam/steam.sh
        ' || { teardown_mounts; die "Steam download failed"; }
    }

    local sock runtime
    sock="$(find_wayland_socket)" || die "ChromeOS Wayland socket not found"
    runtime="$(dirname "$sock")"
    bind_wayland_socket "$sock" || die "could not bind ${sock} into the Steam container"

    trap 'stop_overlay_session; persist_launch_logs; teardown_mounts' EXIT INT TERM
    log "overlaying Steam on ChromeOS via ${sock}"
    log "keeping ui running; sommelier will open a desktop window"
    launch_overlay /usr/local/bin/steam-launch
}

stop_overlay_session() {
    pkill -f /usr/local/bin/sommelier 2>/dev/null || true
    pkill -f /usr/local/bin/Xwayland-steam 2>/dev/null || true
    pkill -f /usr/local/bin/steam-launch 2>/dev/null || true
    pkill -f /opt/steam/steam 2>/dev/null || true
}

overlay_session_running() {
    pgrep -f /usr/local/bin/sommelier >/dev/null 2>&1
}

run_overlay_client() {
    # Reuse a live Steam/Xwayland session so Terminal and Minecraft
    # can open without killing the current desktop overlay.
    if overlay_session_running; then
        log "attaching to the existing overlay session"
        CONTAINER_DISPLAY="${STEAM_DISPLAY}" container_exec "$@"
        return $?
    fi
    prepare_desktop_overlay
    trap 'stop_overlay_session; teardown_mounts' EXIT INT TERM
    launch_overlay "$@"
}

launch_overlay() {
    local sock runtime render
    sock="$(find_wayland_socket)" || die "ChromeOS Wayland socket not found"
    runtime="$(dirname "$sock")"
    bind_wayland_socket "$sock" || die "could not bind ${sock} into the Steam container"
    render="$(nvidia_render_node)"
    # The game already renders on the RTX. The slow path was presentation:
    # Xwayland copied every frame through shared memory. Hardware presentation
    # needs the NVIDIA render node, glamor, dmabuf handoff to Ash, and explicit
    # fences because NVIDIA does not provide implicit sync.
    if [ -e "$render" ] && [ -e "${ROOTFS}/usr/lib/x86_64-linux-gnu/gbm/nvidia-drm_gbm.so" ]; then
        log "presenting with NVIDIA glamor, dmabuf, and explicit fences on ${render}"
        container_exec /usr/bin/env -i \
            HOME=/root TERM="${TERM:-xterm}" \
            XDG_RUNTIME_DIR="$runtime" \
            WAYLAND_DISPLAY="$(basename "$sock")" \
            PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/local/games:/usr/games \
            VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/nvidia_icd.json \
            GBM_BACKENDS_PATH=/usr/lib/x86_64-linux-gnu/gbm \
            NVIDIA_XWAYLAND_GLAMOR=1 \
            /usr/local/bin/sommelier \
                --noop-driver \
                --display="$(basename "$sock")" \
                --force-drm-device="$render" \
                --glamor \
                --enable-linux-dmabuf \
                --explicit-fence \
                --x-display="${STEAM_DISPLAY}" \
                --xwayland-path=/usr/local/bin/Xwayland-steam \
                --xwayland-gl-driver-path=/usr/lib/x86_64-linux-gnu/nvidia \
                -X -- "$@"
        rc=$?
        persist_launch_logs
        return "$rc"
    fi
    log "NVIDIA render node or GBM backend missing; presenting with software Xwayland"
    container_exec /usr/bin/env -i \
        HOME=/root TERM="${TERM:-xterm}" \
        XDG_RUNTIME_DIR="$runtime" \
        WAYLAND_DISPLAY="$(basename "$sock")" \
        PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/local/games:/usr/games \
        VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/nvidia_icd.json \
        /usr/local/bin/sommelier \
            --noop-driver \
            --display="$(basename "$sock")" \
            --x-display="${STEAM_DISPLAY}" \
            --xwayland-path=/usr/local/bin/Xwayland-steam \
            --xwayland-gl-driver-path=/usr/lib/x86_64-linux-gnu/dri \
            -X -- "$@"
    rc=$?
    persist_launch_logs
    return "$rc"
}

prepare_desktop_overlay() {
    stop_overlay_session
    assert_installed_not_usb
    verify_host
    enable_userns
    rootfs_ready || die "no container at ${ROOTFS}; run '${0} create'"
    prepare_overlay_runtime
    prepare_nvidia_gbm
    prepare_nvidia_ngx
    prepare_audio
    ensure_desktop || die "ChromeOS Wayland socket not found; log in to the desktop first"
    if ! vulkan_uses_nvidia; then
        teardown_mounts
        die "Vulkan is not using NVIDIA; leaving the desktop session running"
    fi
}

do_protonup() {
    prepare_desktop_overlay
    [ -x "${ROOTFS}/usr/local/bin/protonup-launch" ] || die "ProtonUp-Qt is not installed in the Steam container"
    trap 'stop_overlay_session; teardown_mounts' EXIT INT TERM
    log "opening ProtonUp-Qt on the ChromeOS desktop"
    launch_overlay /usr/local/bin/protonup-launch
}

do_minecraft() {
    if ! overlay_session_running; then
        prepare_desktop_overlay
    else
        prepare_overlay_runtime
        prepare_nvidia_gbm
        prepare_audio
        ensure_desktop || die "ChromeOS Wayland socket not found; log in to the desktop first"
    fi
    if [ ! -x "${ROOTFS}/usr/bin/minecraft-launcher" ] && [ ! -x "${ROOTFS}/usr/local/bin/minecraft-launch" ]; then
        log "Minecraft launcher is not installed yet; installing the official package"
        container_exec /bin/bash -c '
            export DEBIAN_FRONTEND=noninteractive
            apt-get update
            apt-get install -y --no-install-recommends ca-certificates curl default-jre libgtk-3-0 libnss3 libxss1 libasound2 libopengl0
            curl -fL --retry 3 -o /tmp/Minecraft.deb https://launcher.mojang.com/download/Minecraft.deb
            apt-get install -y /tmp/Minecraft.deb
        ' || { teardown_mounts; die "Minecraft launcher install failed"; }
    fi
    if [ ! -e "${ROOTFS}/usr/lib/x86_64-linux-gnu/libOpenGL.so.0" ]; then
        log "installing libOpenGL for the Minecraft launcher"
        container_exec /bin/bash -c '
            export DEBIAN_FRONTEND=noninteractive
            apt-get update
            apt-get install -y --no-install-recommends libopengl0
        ' || { teardown_mounts; die "libOpenGL install failed"; }
    fi
    log "opening the Minecraft launcher on the ChromeOS desktop"
    run_overlay_client /usr/local/bin/minecraft-launch
}

do_terminal() {
    if ! overlay_session_running; then
        prepare_desktop_overlay
    else
        prepare_overlay_runtime
        prepare_nvidia_gbm
        prepare_audio
        ensure_desktop || die "ChromeOS Wayland socket not found; log in to the desktop first"
    fi
    if [ ! -x "${ROOTFS}/usr/bin/xterm" ]; then
        log "installing xterm in the Steam container"
        container_exec /bin/bash -c '
            export DEBIAN_FRONTEND=noninteractive
            apt-get update
            apt-get install -y --no-install-recommends xterm
        ' || { teardown_mounts; die "xterm install failed"; }
    fi
    log "opening a Steam container terminal"
    run_overlay_client /usr/bin/xterm -fa Monospace -fs 12 -e /bin/bash -l
}

do_install_app() {
    local pkg="${1:-}"
    [ -n "$pkg" ] || die "usage: $0 install-app <package.deb>"
    [ -f "$pkg" ] || die "package not found: $pkg"
    prepare_desktop_overlay
    mkdir -p "${ROOTFS}/tmp"
    cp -f "$pkg" "${ROOTFS}/tmp/nvidia-install-app.deb"
    container_exec /bin/bash -c '
        export DEBIAN_FRONTEND=noninteractive
        apt-get update
        apt-get install -y /tmp/nvidia-install-app.deb
    ' || { teardown_mounts; die "package install failed"; }
    teardown_mounts
    log "installed ${pkg}"
}

case "$ACTION" in
    create)  do_create ;;
    enter)   container_exec /bin/bash; teardown_mounts ;;
    steam)   do_steam ;;
    terminal) do_terminal ;;
    protonup) do_protonup ;;
    minecraft) do_minecraft ;;
    install-app) do_install_app "${1:-}" ;;
    verify)  do_verify ;;
    destroy) teardown_mounts; rm -rf "$CONTAINER_ROOT"; log "removed ${CONTAINER_ROOT}" ;;
    *)       die "unknown action: ${ACTION}" ;;
esac
