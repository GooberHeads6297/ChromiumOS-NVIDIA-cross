#!/bin/bash
# Rebuild chromeos-chrome from the local chrome_root with dual-monitor,
# primary-only game fullscreen, and Exo freeze patches.
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CROS_CHECKOUT="${CROS_CHECKOUT:-${HOME}/chromiumos}"
BOARD=nvidia-generic
export PATH="${PATH}:${HOME}/depot_tools:${CROS_CHECKOUT}/chromite/bin"

"${REPO_ROOT}/sdk/build.sh" --board "$BOARD" link

CHROME_SRC_ROOT="${CROS_CHECKOUT}/chrome_root"
( cd "$CHROME_SRC_ROOT" && "${HOME}/depot_tools/gclient" runhooks )
grep -q 'nvidia-generic: exposing' \
  "${CHROME_SRC_ROOT}/src/ui/ozone/platform/drm/common/drm_util.cc"
grep -q 'HDMI-A-3' \
  "${CHROME_SRC_ROOT}/src/ui/display/manager/display_manager.cc"
grep -q 'captured_relative_motion' \
  "${CHROME_SRC_ROOT}/src/components/exo/pointer.cc"
grep -q 'guest_os application IDs and need pointer lock' \
  "${CHROME_SRC_ROOT}/src/chrome/browser/ash/exo/chrome_security_delegate.cc"

cd "$CROS_CHECKOUT"
chmod +x "${CROS_CHECKOUT}/siso-j6/siso"
# Chrome compile job count is capped in the chromeos-chrome ebuild.
./chromite/bin/cros_sdk -- sudo cp /mnt/host/source/siso-j6/siso /usr/local/bin/siso
./chromite/bin/cros_sdk -- sudo chmod +x /usr/local/bin/siso
exec ./chromite/bin/cros_sdk --chrome-root="${CHROME_SRC_ROOT}" -- bash -c \
  "set -euo pipefail; export CHROME_ORIGIN=LOCAL_SOURCE; export CHROME_ROOT=/mnt/host/source/chrome_root; emerge-${BOARD} -v chromeos-base/chromeos-chrome"
