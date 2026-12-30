#!/bin/bash
# Compatibility wrapper. Use tools/strip-chrome.sh.
exec "$(cd "$(dirname "$0")" && pwd)/strip-chrome.sh" "$@"
