#!/bin/bash
set -euo pipefail
export PATH=/usr/bin:/bin
CROS_CHECKOUT="${CROS_CHECKOUT:-${HOME}/chromiumos}"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
src="${CROS_CHECKOUT}/chrome_root/src"
for p in "${REPO_ROOT}/patches/chrome/"*.patch; do
  echo "== $(basename "$p")"
  patch -d "$src" -p1 --forward --batch --dry-run < "$p" >/tmp/patch-dry.txt 2>&1 || true
  if grep -q 'Reversed (or previously applied) patch detected' /tmp/patch-dry.txt; then
    echo already-applied
    continue
  fi
  if grep -q 'FAILED\|unexpected end of file\|malformed' /tmp/patch-dry.txt; then
    echo FAIL
    cat /tmp/patch-dry.txt
    exit 1
  fi
  patch -d "$src" -p1 --forward --batch < "$p"
done
