#!/bin/bash
# Verify the tree can be published without local secrets or vendor blobs.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

fail=0
note() { printf '%s\n' "$*"; }
bad() { printf 'FAIL %s\n' "$*" >&2; fail=1; }

need_file() {
  [ -f "$1" ] || bad "missing $1"
}

need_file LICENSE
need_file TRADEMARKS.md
need_file .gitignore
need_file .gitattributes
need_file safety/machine.local.conf.example

ignored() {
  git check-ignore -q "$1"
}

if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  ignored vendor || bad "vendor/ is not gitignored"
  ignored safety/machine.local.conf || bad "safety/machine.local.conf is not gitignored"
  if [ -e overlay/overlay-nvidia-generic/sys-firmware/amdgpu-raphael-firmware/files/gc_10_3_6_ce.bin ]; then
    ignored overlay/overlay-nvidia-generic/sys-firmware/amdgpu-raphael-firmware/files/gc_10_3_6_ce.bin \
      || bad "AMDGPU firmware binaries are not gitignored"
  fi

  tracked_forbidden=$(git ls-files | grep -E '(^vendor/|^safety/machine\.local\.conf$|\.rom$|amdgpu-raphael-firmware/files/.*\.bin$)' || true)
  if [ -n "$tracked_forbidden" ]; then
    bad "forbidden files are tracked by git"
    printf '%s\n' "$tracked_forbidden" >&2
  fi
else
  bad "not a git checkout; publish with git, not a folder zip"
fi

# Scan publishable files for machine-local identifiers without printing them.
scan_list=$(mktemp)
trap 'rm -f "$scan_list"' EXIT
{
  git ls-files
  git ls-files --others --exclude-standard
} | sort -u > "$scan_list"

if [ -r safety/machine.local.conf ]; then
  # shellcheck disable=SC1091
  . safety/machine.local.conf
  for value in \
    "${INSTALL_TARGET_SERIAL:-}" \
    "${INSTALL_TARGET_UNIQUE_ID:-}" \
    "${INSTALL_TARGET_VOLUME_GUID:-}" \
    "${WINDOWS_BOOT_SERIAL:-}" \
    "${WINDOWS_SYSTEM_SERIAL:-}" \
    "${DATA_DISK_SERIAL:-}" \
    ${FORBIDDEN_DISK_SERIALS:-}
  do
    [ -n "$value" ] || continue
    if grep -F -l -- "$value" $(cat "$scan_list") >/dev/null 2>&1; then
      bad "a local disk identifier appears in a publishable file"
    fi
  done
fi

if grep -F -l -e 'BEGIN PRIVATE KEY' -e 'BEGIN OPENSSH PRIVATE KEY' $(grep -v '^tools/check-public-upload.sh$' "$scan_list") >/dev/null 2>&1; then
  bad "a private key appears in a publishable file"
fi

if [ "$fail" -ne 0 ]; then
  exit 1
fi

note "Public upload check passed."
note "Publish with git. Do not zip the working folder."
