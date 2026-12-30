# Board kernel command line for nvidia-generic.
#
# ChromeOS leaves console= empty, which hides kernel messages. Keep a text
# console on tty0. NVIDIA modesetting is left to modprobe.d so the recovery
# console and the RTX KMS path can be changed without rebuilding the kernel.

modify_kernel_command_line() {
  local cfg="$1"
  if grep -qx 'console=' "$cfg"; then
    sed -i 's/^console=$/console=tty0/' "$cfg"
  elif ! grep -q '^console=tty0$' "$cfg"; then
    echo 'console=tty0' >> "$cfg"
  fi
}
