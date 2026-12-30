#!/bin/bash
# tools/install-volume-e.sh -- host-side entry for putting ChromiumOS on volume E.
#
# WSL cannot see the Samsung 960 PRO until Windows attaches it. This wrapper
# asks Windows to identify the disk by the serial in safety/machine.local.conf, then either
# dry-runs or writes the built image. Drive letter and disk number are never
# used as identity.
#
# Usage:
#   ./tools/install-volume-e.sh
#   ./tools/install-volume-e.sh --dry-run
#   ./tools/install-volume-e.sh --write

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "${REPO_ROOT}/safety/lib-common.sh"
load_limits

WRITE=0
for arg in "$@"; do
    case "$arg" in
        --write) WRITE=1 ;;
        --dry-run) WRITE=0 ;;
        -h|--help)
            sed -n '1,16p' "$0"
            exit 0
            ;;
        *) die "unknown argument: $arg" ;;
    esac
done

PS1_WIN="$(wslpath -w "${REPO_ROOT}/tools/install-volume-e.ps1")"
[ -n "$PS1_WIN" ] || die "cannot convert install-volume-e.ps1 to a Windows path"

IMAGE="${CROS_CHECKOUT:-${HOME}/chromiumos}/src/build/images/nvidia-generic/latest/chromiumos_test_image.bin"

banner "volume E serial dry-run"
if [ "$WRITE" -eq 0 ]; then
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PS1_WIN"
    rc=$?
    if [ ! -f "$IMAGE" ]; then
        warn "no image at ${IMAGE}"
        warn "volume E was not written"
        exit 2
    fi
    exit "$rc"
fi

[ -f "$IMAGE" ] || die "no image at ${IMAGE}; build it before writing volume E"
warn "about to write ${IMAGE} to the local ChromiumOS disk"
warn "Windows will ask for Administrator approval so the disk can be attached to WSL"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PS1_WIN" -Write
