/* GLVND EGL vendor that loads NVIDIA only for steamwebhelper and games.
 * The Steam SDL updater stalls when NVIDIA GL is forced on the Steam process,
 * and steamwebhelper cannot be replaced because Steam verifies it by size.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

typedef int EGLBoolean;
typedef struct __EGLapiExportsRec __EGLapiExports;
typedef struct __EGLvendorInfoRec __EGLvendorInfo;
typedef struct __EGLapiImportsRec __EGLapiImports;
typedef EGLBoolean (*__PFNEGLMAINPROC)(uint32_t, const __EGLapiExports *,
                                       __EGLvendorInfo *, __EGLapiImports *);

static int process_wants_nvidia(void) {
  char exe[512];
  ssize_t n = readlink("/proc/self/exe", exe, sizeof(exe) - 1);
  if (n < 0)
    return 0;
  exe[n] = 0;
  if (strstr(exe, "steamwebhelper"))
    return 1;
  /* The updater and the Steam client itself stay on Mesa. Games and Proton
   * helpers take the NVIDIA vendor. */
  if (strstr(exe, "/steamrt64/steam") || strstr(exe, "/ubuntu12_32/steam") ||
      strstr(exe, "/bin/steam"))
    return 0;
  return 1;
}

EGLBoolean __egl_Main(uint32_t version, const __EGLapiExports *exports,
                      __EGLvendorInfo *vendor, __EGLapiImports *imports) {
  const char *path =
      process_wants_nvidia() ? "libEGL_nvidia.so.0" : "libEGL_mesa.so.0";
  void *handle = dlopen(path, RTLD_NOW | RTLD_LOCAL);
  __PFNEGLMAINPROC real_main;
  if (!handle)
    return 0;
  real_main = (__PFNEGLMAINPROC)dlsym(handle, "__egl_Main");
  if (!real_main)
    return 0;
  return real_main(version, exports, vendor, imports);
}
