#!/bin/bash
# steam-launch.sh -- launch Steam inside the container with sane Proton defaults.
set -uo pipefail

NVIDIA_LIB_DIR=/usr/lib/x86_64-linux-gnu/nvidia
NVIDIA_LIB32_DIR=/usr/lib/i386-linux-gnu/nvidia

export DISPLAY="${DISPLAY:-:0}"
export LD_LIBRARY_PATH="${NVIDIA_LIB_DIR}:${NVIDIA_LIB32_DIR}:${LD_LIBRARY_PATH:-}"
export VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/nvidia_icd.json
# The GLVND selector loads NVIDIA EGL only for steamwebhelper and games.
# The Steam process and SDL updater stay on Mesa. steamwebhelper is not
# replaced, and LD_PRELOAD stays unset because Steam verifies that binary.
unset LD_PRELOAD
if [ -f /usr/share/glvnd/egl_vendor.d/00_nvidia_select.json ]; then
    export __EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/00_nvidia_select.json
    export __GLX_VENDOR_LIBRARY_NAME=mesa
else
    unset __GLX_VENDOR_LIBRARY_NAME
    unset __EGL_VENDOR_LIBRARY_FILENAMES
fi

export STEAM_COMPAT_CLIENT_INSTALL_PATH=/opt/steam
export PROTON_ENABLE_NVAPI=1
export PROTON_HIDE_NVIDIA_GPU=0
export PROTON_ENABLE_NGX_UPDATER=1
export DXVK_ENABLE_NVAPI=1
# Proton resolves libGLX_nvidia into the nvidia/ directory and then looks
# for nvngx.dll under nvidia/wine beside that resolved library.
if [ -f /usr/lib/x86_64-linux-gnu/nvidia/nvidia/wine/nvngx.dll ]; then
    export NVIDIA_WINE_DLL_DIR=/usr/lib/x86_64-linux-gnu/nvidia/nvidia/wine
elif [ -f /usr/lib/x86_64-linux-gnu/nvidia/wine/nvngx.dll ]; then
    export NVIDIA_WINE_DLL_DIR=/usr/lib/x86_64-linux-gnu/nvidia/wine
fi

export __GL_SHADER_DISK_CACHE=1
export __GL_SHADER_DISK_CACHE_PATH=/var/cache/nvidia-shaders
export DXVK_STATE_CACHE_PATH=/var/cache/dxvk
mkdir -p "$__GL_SHADER_DISK_CACHE_PATH" "$DXVK_STATE_CACHE_PATH" 2>/dev/null || true

export __GL_SYNC_TO_VBLANK=0
export DXVK_HUD="${DXVK_HUD:-}"
export DXVK_LOG_LEVEL="${DXVK_LOG_LEVEL:-warn}"

vulkan_summary() {
    # A set DISPLAY makes vulkaninfo open Xwayland. Check the NVIDIA ICD
    # without a display, the same way verify does.
    env -u DISPLAY -u WAYLAND_DISPLAY vulkaninfo --summary
}

if ! vulkan_summary 2>/dev/null | grep -qi nvidia; then
    echo "ERROR: Vulkan is not being served by the NVIDIA driver." >&2
    vulkan_summary >&2 || true
    echo "       Run 'setup-steam-container verify' on the host and fix that first." >&2
    exit 1
fi

echo "Vulkan: $(vulkan_summary 2>/dev/null | grep -i deviceName | head -1 | sed 's/^ *//')" >&2
echo "DISPLAY=${DISPLAY}" >&2

start_audio() {
    # Proton prefers PulseAudio. Keep the Wayland runtime directory alone and
    # give Pulse its own socket. CRAS opens are timed out so a silent device
    # cannot freeze the Skalla logo or a Steam trailer.
    local pulse_runtime=/tmp/runtime-steam
    local audio_log=/home/steam/.local/share/nvidia-audio.log
    mkdir -p "$pulse_runtime" /home/steam/.local/share
    chmod 700 "$pulse_runtime" 2>/dev/null || true
    {
        echo "==== $(date -u +%Y-%m-%dT%H:%M:%SZ) audio start ===="
        ls -l /run/cras 2>&1 || true
        if command -v timeout >/dev/null 2>&1; then
            timeout 3 aplay -D cras -d 1 -q /dev/zero >/tmp/cras-probe.log 2>&1
            echo "cras probe exit=$?"
            cat /tmp/cras-probe.log 2>/dev/null || true
        fi
    } >"$audio_log" 2>&1 || true
    if command -v pulseaudio >/dev/null 2>&1; then
        if ! HOME=/home/steam XDG_RUNTIME_DIR="$pulse_runtime" pulseaudio --check >/dev/null 2>&1; then
            HOME=/home/steam XDG_RUNTIME_DIR="$pulse_runtime" \
                timeout 5 pulseaudio --start --exit-idle-time=-1 --log-target=stderr \
                >/tmp/pulse-steam.log 2>&1 || true
        fi
        export PULSE_SERVER="unix:${pulse_runtime}/pulse/native"
        if HOME=/home/steam XDG_RUNTIME_DIR="$pulse_runtime" timeout 3 pactl info >/tmp/pactl-info.log 2>&1; then
            if HOME=/home/steam XDG_RUNTIME_DIR="$pulse_runtime" \
                timeout 3 pactl load-module module-alsa-sink device=cras sink_name=cras_out \
                >>"$audio_log" 2>&1; then
                HOME=/home/steam XDG_RUNTIME_DIR="$pulse_runtime" \
                    timeout 3 pactl load-module module-alsa-source device=cras source_name=cras_in \
                    >>"$audio_log" 2>&1 || true
                HOME=/home/steam XDG_RUNTIME_DIR="$pulse_runtime" \
                    timeout 3 pactl set-default-sink cras_out >>"$audio_log" 2>&1 || true
                HOME=/home/steam XDG_RUNTIME_DIR="$pulse_runtime" \
                    timeout 3 pactl set-default-source cras_in >>"$audio_log" 2>&1 || true
                echo "audio cras sink ready" >>"$audio_log"
            else
                echo "WARNING: CRAS sink did not open; leaving the fallback sink" >>"$audio_log"
            fi
        else
            echo "WARNING: PulseAudio did not answer" >>"$audio_log"
            cat /tmp/pulse-steam.log >>"$audio_log" 2>/dev/null || true
        fi
        echo "audio pulse ${PULSE_SERVER}" >&2
        cat "$audio_log" >&2 || true
    else
        echo "WARNING: pulseaudio missing; using ALSA CRAS directly" >&2
    fi
}

start_session_bus() {
    # SteamRT relaunches itself through dbus-launch. The container has no
    # desktop session bus, so start one before the client comes up.
    if [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
        return 0
    fi
    if command -v dbus-launch >/dev/null 2>&1; then
        eval "$(dbus-launch --sh-syntax)"
        export DBUS_SESSION_BUS_ADDRESS DBUS_SESSION_BUS_PID
        echo "session bus ${DBUS_SESSION_BUS_ADDRESS}" >&2
        return 0
    fi
    echo "ERROR: dbus-launch is missing; SteamRT cannot start its session bus." >&2
    exit 1
}

run_as_steam() {
    # Keep DISPLAY and the NVIDIA Vulkan ICD, but Steam must not inherit
    # HOME=/root. User steam cannot create /root/.steam.
    export HOME=/home/steam
    export USER=steam
    export LOGNAME=steam
    if command -v runuser >/dev/null 2>&1; then
        exec runuser -u steam --preserve-environment -- "$@"
    fi
    if command -v setpriv >/dev/null 2>&1; then
        exec setpriv --reuid=steam --regid=steam --init-groups -- "$@"
    fi
    if command -v su >/dev/null 2>&1; then
        exec su -s /bin/bash steam -c 'exec "$0" "$@"' -- "$@"
    fi
    echo "ERROR: cannot switch to user steam; runuser/setpriv/su are missing." >&2
    exit 1
}

if [ "$(id -u)" -eq 0 ] && id steam >/dev/null 2>&1; then
    mkdir -p /home/steam /home/steam/.steam
    chown -R steam:steam /home/steam /opt/steam /var/cache/nvidia-shaders /var/cache/dxvk 2>/dev/null || true
    if [ -x /opt/steam/steam ]; then
        run_as_steam /usr/local/bin/steam-launch "$@"
    fi
    run_as_steam /usr/local/bin/steam-launch "$@"
fi

start_session_bus
start_audio

restore_steamwebhelper() {
    local dir=/home/steam/.local/share/Steam/steamrt64
    local helper="$dir/steamwebhelper"
    local real="$dir/steamwebhelper.real"
    # Steam verifies steamwebhelper by size. A wrapper makes the updater
    # reinstall the client and then the relaunch loses the X connection.
    if [ -f "$helper" ] && grep -q nvidia-gl-wrapper "$helper" 2>/dev/null; then
        if [ -x "$real" ]; then
            mv -f "$real" "$helper"
        fi
    fi
    if [ -f "$helper" ] && [ -f "$real" ] && ! grep -q nvidia-gl-wrapper "$helper" 2>/dev/null; then
        rm -f "$real"
    fi
}

restore_steamwebhelper

if [ -x /opt/steam/steam ]; then
    exec /opt/steam/steam "$@"
fi
exec /opt/steam/steam.sh "$@"
