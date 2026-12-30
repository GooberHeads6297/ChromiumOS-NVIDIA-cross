#define _GNU_SOURCE
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* Steam verifies steamwebhelper by size, so the binary cannot be wrapped.
 * The SDL updater stalls when the whole Steam process is forced onto NVIDIA GL.
 * This preload turns the NVIDIA GL vendors on only for steamwebhelper. */
__attribute__((constructor)) static void enable_nvidia_gl_for_webhelper(void) {
  char path[512];
  ssize_t n = readlink("/proc/self/exe", path, sizeof(path) - 1);
  if (n < 0)
    return;
  path[n] = '\0';
  if (!strstr(path, "steamwebhelper"))
    return;
  setenv("__GLX_VENDOR_LIBRARY_NAME", "nvidia", 1);
  setenv("__EGL_VENDOR_LIBRARY_FILENAMES",
         "/usr/share/glvnd/egl_vendor.d/10_nvidia.json", 1);
}
