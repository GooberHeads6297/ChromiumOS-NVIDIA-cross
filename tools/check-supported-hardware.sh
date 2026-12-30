#!/bin/bash
# Confirm this host matches the CPU and GPU this board was brought up on.
set -euo pipefail

cpu_ok=0
gpu_ok=0
igpu_ok=0

if grep -q 'Ryzen 9 7900X' /proc/cpuinfo; then
  cpu_ok=1
fi
if command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi --query-gpu=name --format=csv,noheader | grep -q 'RTX 4070 Ti SUPER'; then
  gpu_ok=1
fi
if lspci -nn | grep -q '1002:164e'; then
  igpu_ok=1
fi

echo "CPU Ryzen 9 7900X: $([ "$cpu_ok" -eq 1 ] && echo yes || echo no)"
echo "GPU RTX 4070 Ti SUPER: $([ "$gpu_ok" -eq 1 ] && echo yes || echo no)"
echo "iGPU Raphael 1002:164e: $([ "$igpu_ok" -eq 1 ] && echo yes || echo no)"

if [ "$cpu_ok" -eq 1 ] && [ "$gpu_ok" -eq 1 ] && [ "$igpu_ok" -eq 1 ]; then
  echo "This host matches the supported CPU and GPU set."
  exit 0
fi

echo "This host does not match the supported CPU and GPU set." >&2
exit 1
