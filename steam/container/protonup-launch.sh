#!/bin/bash
set -uo pipefail
if [ -x /opt/protonup-qt/AppRun ]; then
    exec /usr/local/bin/overlay-app-launch /opt/protonup-qt/AppRun "$@"
fi
if [ -x /opt/protonup-qt/usr/bin/protonup-qt ]; then
    exec /usr/local/bin/overlay-app-launch /opt/protonup-qt/usr/bin/protonup-qt "$@"
fi
echo "ProtonUp-Qt is not installed under /opt/protonup-qt" >&2
exit 1
