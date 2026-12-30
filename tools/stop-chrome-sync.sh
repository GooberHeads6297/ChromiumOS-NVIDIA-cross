#!/bin/bash
set -u
export PATH=/usr/bin:/bin
pkill -f '/tmp/git-cache' || true
pkill -f 'chromite/bin/sync_chrome' || true
sleep 2
rm -rf /tmp/git-cache
df -h /tmp
