#!/bin/bash
# Compatibility wrapper. Use tools/install-nvidia-job.sh.
# The host installer now copies install-nvidia-job.sh. This file remains so an
# older temp copy path does not silently keep machine serials.
echo "use tools/install-nvidia-job.sh with REPO_ROOT set" >&2
exit 1
