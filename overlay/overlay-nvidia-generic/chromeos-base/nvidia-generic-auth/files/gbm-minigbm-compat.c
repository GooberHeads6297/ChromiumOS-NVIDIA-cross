/* libgbm.so.1 stand-in: Mesa GBM + NVIDIA allocator for renderable scanout.
 *
 * Dumb BOs SetCrtc OK but GL FBO incomplete (0x8CD6) — NVIDIA cannot render
 * into kernel dumb memory. NVIDIA allocator BOs are GPU-renderable; pair with
 * NVIDIA-first EGL so eglCreateImage works (Mesa returned 0x3003/0x3009).
 *
 * Real Mesa frontend: libgbm-mesa.so.1 beside this file.
 * GBM_BACKENDS_PATH must contain nvidia-drm_gbm.so -> libnvidia-allocator.so.1.
 * amdgpu minigbm create SIGSEGVs once Mesa GBM is loaded (gallium DRI init).
 * The connected panel is on NVIDIA, so non-NVIDIA fds return NULL.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <drm/drm.h>
#include <fcntl.h>
#include <linux/dma-buf.h>
#include <poll.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

#ifndef DRM_FORMAT_MOD_INVALID
#define DRM_FORMAT_MOD_INVALID ((1ULL << 56) - 1)
#endif

struct gbm_device;
struct gbm_bo;
struct gbm_surface;

#define LOAD()                                                                 \
  do {                                                                         \
    if (!real_gbm_create_device)                                               \
      load_mesa();                                                             \
    if (!minigbm)                                                              \
      load_minigbm();                                                          \
  } while (0)

static void *mesa;
static void *minigbm;
static void load_mesa(void);
static void load_minigbm(void);

static struct gbm_device *(*real_gbm_create_device)(int);
static void (*real_gbm_device_destroy)(struct gbm_device *);
static int (*real_gbm_device_get_fd)(struct gbm_device *);
static const char *(*real_gbm_device_get_backend_name)(struct gbm_device *);
static int (*real_gbm_device_is_format_supported)(struct gbm_device *, uint32_t,
                                                  uint32_t);
static int (*real_gbm_device_get_format_modifier_plane_count)(struct gbm_device *,
                                                              uint32_t, uint64_t);
static struct gbm_bo *(*real_gbm_bo_create)(struct gbm_device *, uint32_t,
                                            uint32_t, uint32_t, uint32_t);
static struct gbm_bo *(*real_gbm_bo_create_with_modifiers)(struct gbm_device *,
                                                           uint32_t, uint32_t,
                                                           uint32_t,
                                                           const uint64_t *,
                                                           unsigned int);
static struct gbm_bo *(*real_gbm_bo_create_with_modifiers2)(struct gbm_device *,
                                                            uint32_t, uint32_t,
                                                            uint32_t,
                                                            const uint64_t *,
                                                            unsigned int,
                                                            uint32_t);
static struct gbm_bo *(*real_gbm_bo_import)(struct gbm_device *, uint32_t, void *,
                                            uint32_t);
static void (*real_gbm_bo_destroy)(struct gbm_bo *);
static uint32_t (*real_gbm_bo_get_width)(struct gbm_bo *);
static uint32_t (*real_gbm_bo_get_height)(struct gbm_bo *);
static uint32_t (*real_gbm_bo_get_stride)(struct gbm_bo *);
static uint32_t (*real_gbm_bo_get_stride_for_plane)(struct gbm_bo *, int);
static uint32_t (*real_gbm_bo_get_format)(struct gbm_bo *);
static uint32_t (*real_gbm_bo_get_bpp)(struct gbm_bo *);
static uint32_t (*real_gbm_bo_get_offset)(struct gbm_bo *, int);
static uint32_t (*real_gbm_bo_get_plane_count)(struct gbm_bo *);
static int (*real_gbm_bo_get_fd)(struct gbm_bo *);
static int (*real_gbm_bo_get_fd_for_plane)(struct gbm_bo *, int);
static uint64_t (*real_gbm_bo_get_modifier)(struct gbm_bo *);
typedef union gbm_bo_handle {
  void *ptr;
  int32_t s32;
  uint32_t u32;
  int64_t s64;
  uint64_t u64;
} gbm_bo_handle;
static gbm_bo_handle (*real_gbm_bo_get_handle)(struct gbm_bo *);
static gbm_bo_handle (*real_gbm_bo_get_handle_for_plane)(struct gbm_bo *, int);
static struct gbm_device *(*real_gbm_bo_get_device)(struct gbm_bo *);
static void (*real_gbm_bo_set_user_data)(struct gbm_bo *, void *,
                                         void (*)(struct gbm_bo *, void *));
static void *(*real_gbm_bo_get_user_data)(struct gbm_bo *);
static void *(*real_gbm_bo_map)(struct gbm_bo *, uint32_t, uint32_t, uint32_t,
                                uint32_t, uint32_t, uint32_t *, void **);
static void (*real_gbm_bo_unmap)(struct gbm_bo *, void *);
static int (*real_gbm_bo_write)(struct gbm_bo *, const void *, size_t);
static struct gbm_surface *(*real_gbm_surface_create)(struct gbm_device *,
                                                      uint32_t, uint32_t,
                                                      uint32_t, uint32_t);
static void (*real_gbm_surface_destroy)(struct gbm_surface *);
static struct gbm_bo *(*real_gbm_surface_lock_front_buffer)(struct gbm_surface *);
static void (*real_gbm_surface_release_buffer)(struct gbm_surface *,
                                               struct gbm_bo *);
static int (*real_gbm_surface_has_free_buffers)(struct gbm_surface *);

#define GBM_BO_USE_SCANOUT (1u << 0)
#define GBM_BO_USE_CURSOR (1u << 1)
#define GBM_BO_USE_RENDERING (1u << 2)
#define GBM_BO_USE_WRITE (1u << 3)
#define GBM_BO_USE_LINEAR (1u << 4)
/* ChromeOS/minigbm and Mesa disagree on bit 5:
 *   minigbm TEXTURING = 1<<5, PROTECTED = 1<<8
 *   Mesa    PROTECTED = 1<<5
 * Chrome is built against minigbm, so TEXTURING arrives as Mesa PROTECTED
 * and NVIDIA's is_format_supported SIGSEGVs. Map before any Mesa call. */
#define CROS_GBM_BO_USE_TEXTURING (1u << 5)
#define CROS_GBM_BO_USE_PROTECTED (1u << 8)
#define MESA_GBM_BO_USE_PROTECTED (1u << 5)
#define GBM_BO_IMPORT_FD 0x5503u
#define GBM_BO_IMPORT_FD_MODIFIER 0x5505u
#define GBM_MAX_PLANES 4

/* Matches Mesa/minigbm gbm_import_fd_modifier_data (verify-only import). */
struct gbm_import_fd_modifier_data {
  uint32_t width;
  uint32_t height;
  uint32_t format;
  uint32_t num_fds;
  int fds[GBM_MAX_PLANES];
  int strides[GBM_MAX_PLANES];
  int offsets[GBM_MAX_PLANES];
  uint64_t modifier;
};

struct gbm_import_fd_data {
  int fd;
  uint32_t width;
  uint32_t height;
  uint32_t stride;
  uint32_t format;
};

static unsigned g_import_fail_logs;
static unsigned g_import_fake_logs;
static unsigned g_format_logs;

static void wait_nvidia_dmabuf(int fd) {
  /* A blocking fence wait in Chrome's GPU process stalls Ash. NVIDIA has no
   * implicit sync, and Mutter's fix is to poll the fence on the event loop
   * instead of waiting here. Sommelier already waits before handing the
   * buffer to Ash, so this import path only checks whether the fence is
   * already signaled. */
  struct dma_buf_export_sync_file sync_file;
  struct pollfd pfd;
  if (fd < 0)
    return;
  memset(&sync_file, 0, sizeof(sync_file));
  sync_file.flags = DMA_BUF_SYNC_READ;
  if (ioctl(fd, DMA_BUF_IOCTL_EXPORT_SYNC_FILE, &sync_file) != 0)
    return;
  pfd.fd = sync_file.fd;
  pfd.events = POLLIN;
  pfd.revents = 0;
  poll(&pfd, 1, 0);
  close(sync_file.fd);
}

static void remember_client_handle(struct gbm_bo *bo, uint32_t width,
                                   uint32_t height) {
  FILE *f;
  gbm_bo_handle handle;
  if (!bo || !real_gbm_bo_get_handle)
    return;
  handle = real_gbm_bo_get_handle(bo);
  f = fopen("/usr/local/tmp/nvidia-client-handles", "a");
  if (!f)
    return;
  fprintf(f, "%u %u %u\n", handle.u32, width, height);
  fclose(f);
}

static uint32_t cros_to_mesa_usage(uint32_t u) {
  uint32_t m = 0;
  if (u & GBM_BO_USE_SCANOUT)
    m |= GBM_BO_USE_SCANOUT;
  if (u & GBM_BO_USE_CURSOR)
    m |= GBM_BO_USE_CURSOR;
  if (u & GBM_BO_USE_RENDERING)
    m |= GBM_BO_USE_RENDERING;
  if (u & GBM_BO_USE_WRITE)
    m |= GBM_BO_USE_WRITE;
  if (u & GBM_BO_USE_LINEAR)
    m |= GBM_BO_USE_LINEAR;
  if (u & CROS_GBM_BO_USE_TEXTURING)
    m |= GBM_BO_USE_RENDERING;
  if (u & CROS_GBM_BO_USE_PROTECTED)
    m |= MESA_GBM_BO_USE_PROTECTED;
  return m;
}

static void glog(const char *fmt, ...) {
  const char *paths[] = {
      "/usr/local/tmp/gbm-compat.log",
      "/mnt/stateful_partition/unencrypted/nvidia-gbm-compat.log",
  };
  for (unsigned i = 0; i < sizeof(paths) / sizeof(paths[0]); i++) {
    FILE *fp = fopen(paths[i], "a");
    va_list ap;
    if (!fp)
      continue;
    va_start(ap, fmt);
    vfprintf(fp, fmt, ap);
    va_end(ap);
    fclose(fp);
  }
}

enum { BE_MESA = 1, BE_MINI = 2 };
#define MAX_TRACK 128
static struct {
  void *ptr;
  int be;
} g_track[MAX_TRACK];

static void track_set(void *p, int be) {
  int i;
  if (!p)
    return;
  for (i = 0; i < MAX_TRACK; i++) {
    if (g_track[i].ptr == p || g_track[i].ptr == NULL) {
      g_track[i].ptr = p;
      g_track[i].be = be;
      return;
    }
  }
}

static void track_del(void *p) {
  int i;
  for (i = 0; i < MAX_TRACK; i++) {
    if (g_track[i].ptr == p) {
      g_track[i].ptr = NULL;
      g_track[i].be = 0;
      return;
    }
  }
}

static int track_get(void *p) {
  int i;
  for (i = 0; i < MAX_TRACK; i++) {
    if (g_track[i].ptr == p)
      return g_track[i].be;
  }
  return BE_MESA;
}

static int drm_driver_name(int fd, char *name, size_t n) {
  struct drm_version v;
  char buf[64];
  if (!name || n == 0)
    return -1;
  name[0] = 0;
  memset(&v, 0, sizeof(v));
  if (ioctl(fd, DRM_IOCTL_VERSION, &v) != 0)
    return -1;
  memset(buf, 0, sizeof(buf));
  memset(&v, 0, sizeof(v));
  v.name = buf;
  v.name_len = sizeof(buf) - 1;
  if (ioctl(fd, DRM_IOCTL_VERSION, &v) != 0)
    return -1;
  if (v.name_len >= sizeof(buf))
    v.name_len = sizeof(buf) - 1;
  buf[v.name_len] = 0;
  strncpy(name, buf, n - 1);
  name[n - 1] = 0;
  return 0;
}

static int is_nvidia_fd(int fd) {
  char name[64];
  if (drm_driver_name(fd, name, sizeof(name)) != 0)
    return 0;
  return strcmp(name, "nvidia-drm") == 0 || strcmp(name, "nvidia") == 0;
}

static void load_mesa(void) {
  const char *path = getenv("MESA_GBM_LIB");
  if (!path)
    path = "/usr/local/lib64/libgbm-mesa.so.1";
  mesa = dlopen(path, RTLD_NOW | RTLD_LOCAL);
  if (!mesa) {
    fprintf(stderr, "gbm-minigbm-compat: dlopen %s: %s\n", path, dlerror());
    return;
  }
#define S(name) real_##name = dlsym(mesa, #name)
  S(gbm_create_device);
  S(gbm_device_destroy);
  S(gbm_device_get_fd);
  S(gbm_device_get_backend_name);
  S(gbm_device_is_format_supported);
  S(gbm_device_get_format_modifier_plane_count);
  S(gbm_bo_create);
  S(gbm_bo_create_with_modifiers);
  S(gbm_bo_create_with_modifiers2);
  S(gbm_bo_import);
  S(gbm_bo_destroy);
  S(gbm_bo_get_width);
  S(gbm_bo_get_height);
  S(gbm_bo_get_stride);
  S(gbm_bo_get_stride_for_plane);
  S(gbm_bo_get_format);
  S(gbm_bo_get_bpp);
  S(gbm_bo_get_offset);
  S(gbm_bo_get_plane_count);
  S(gbm_bo_get_fd);
  S(gbm_bo_get_fd_for_plane);
  S(gbm_bo_get_modifier);
  S(gbm_bo_get_handle);
  S(gbm_bo_get_handle_for_plane);
  S(gbm_bo_get_device);
  S(gbm_bo_set_user_data);
  S(gbm_bo_get_user_data);
  S(gbm_bo_map);
  S(gbm_bo_unmap);
  S(gbm_bo_write);
  S(gbm_surface_create);
  S(gbm_surface_destroy);
  S(gbm_surface_lock_front_buffer);
  S(gbm_surface_release_buffer);
  S(gbm_surface_has_free_buffers);
#undef S
}

static struct gbm_device *(*mini_gbm_create_device)(int);
static void (*mini_gbm_device_destroy)(struct gbm_device *);
static int (*mini_gbm_device_get_fd)(struct gbm_device *);
static const char *(*mini_gbm_device_get_backend_name)(struct gbm_device *);
static int (*mini_gbm_device_is_format_supported)(struct gbm_device *, uint32_t,
                                                 uint32_t);
static int (*mini_gbm_device_get_format_modifier_plane_count)(struct gbm_device *,
                                                              uint32_t, uint64_t);
static struct gbm_bo *(*mini_gbm_bo_create)(struct gbm_device *, uint32_t,
                                           uint32_t, uint32_t, uint32_t);
static struct gbm_bo *(*mini_gbm_bo_create_with_modifiers)(struct gbm_device *,
                                                          uint32_t, uint32_t,
                                                          uint32_t,
                                                          const uint64_t *,
                                                          unsigned int);
static struct gbm_bo *(*mini_gbm_bo_create_with_modifiers2)(struct gbm_device *,
                                                           uint32_t, uint32_t,
                                                           uint32_t,
                                                           const uint64_t *,
                                                           unsigned int,
                                                           uint32_t);
static struct gbm_bo *(*mini_gbm_bo_import)(struct gbm_device *, uint32_t, void *,
                                           uint32_t);
static void (*mini_gbm_bo_destroy)(struct gbm_bo *);
static uint32_t (*mini_gbm_bo_get_width)(struct gbm_bo *);
static uint32_t (*mini_gbm_bo_get_height)(struct gbm_bo *);
static uint32_t (*mini_gbm_bo_get_stride)(struct gbm_bo *);
static uint32_t (*mini_gbm_bo_get_stride_for_plane)(struct gbm_bo *, int);
static uint32_t (*mini_gbm_bo_get_format)(struct gbm_bo *);
static uint32_t (*mini_gbm_bo_get_bpp)(struct gbm_bo *);
static uint32_t (*mini_gbm_bo_get_offset)(struct gbm_bo *, int);
static uint32_t (*mini_gbm_bo_get_plane_count)(struct gbm_bo *);
static int (*mini_gbm_bo_get_fd)(struct gbm_bo *);
static int (*mini_gbm_bo_get_fd_for_plane)(struct gbm_bo *, int);
static uint64_t (*mini_gbm_bo_get_modifier)(struct gbm_bo *);
static gbm_bo_handle (*mini_gbm_bo_get_handle)(struct gbm_bo *);
static gbm_bo_handle (*mini_gbm_bo_get_handle_for_plane)(struct gbm_bo *, int);
static struct gbm_device *(*mini_gbm_bo_get_device)(struct gbm_bo *);
static void (*mini_gbm_bo_set_user_data)(struct gbm_bo *, void *,
                                         void (*)(struct gbm_bo *, void *));
static void *(*mini_gbm_bo_get_user_data)(struct gbm_bo *);
static void *(*mini_gbm_bo_map)(struct gbm_bo *, uint32_t, uint32_t, uint32_t,
                               uint32_t, uint32_t, uint32_t *, void **);
static void (*mini_gbm_bo_unmap)(struct gbm_bo *, void *);
static int (*mini_gbm_bo_write)(struct gbm_bo *, const void *, size_t);
static struct gbm_surface *(*mini_gbm_surface_create)(struct gbm_device *,
                                                      uint32_t, uint32_t,
                                                      uint32_t, uint32_t);
static void (*mini_gbm_surface_destroy)(struct gbm_surface *);
static struct gbm_bo *(*mini_gbm_surface_lock_front_buffer)(struct gbm_surface *);
static void (*mini_gbm_surface_release_buffer)(struct gbm_surface *,
                                               struct gbm_bo *);
static int (*mini_gbm_surface_has_free_buffers)(struct gbm_surface *);

static void load_minigbm(void) {
  if (minigbm)
    return;
  /* minigbm SONAME is libgbm.so.1, same as this shim. A new link map keeps
   * dlopen from handing back the already-loaded shim. */
  minigbm = dlmopen(LM_ID_NEWLM, "/usr/lib64/libminigbm.so.1.0.0",
                    RTLD_NOW | RTLD_LOCAL);
  if (!minigbm) {
    glog("gbm-minigbm-compat: dlmopen minigbm: %s\n", dlerror());
    return;
  }
#define S(name) mini_##name = dlsym(minigbm, #name)
  S(gbm_create_device);
  S(gbm_device_destroy);
  S(gbm_device_get_fd);
  S(gbm_device_get_backend_name);
  S(gbm_device_is_format_supported);
  S(gbm_device_get_format_modifier_plane_count);
  S(gbm_bo_create);
  S(gbm_bo_create_with_modifiers);
  S(gbm_bo_create_with_modifiers2);
  S(gbm_bo_import);
  S(gbm_bo_destroy);
  S(gbm_bo_get_width);
  S(gbm_bo_get_height);
  S(gbm_bo_get_stride);
  S(gbm_bo_get_stride_for_plane);
  S(gbm_bo_get_format);
  S(gbm_bo_get_bpp);
  S(gbm_bo_get_offset);
  S(gbm_bo_get_plane_count);
  S(gbm_bo_get_fd);
  S(gbm_bo_get_fd_for_plane);
  S(gbm_bo_get_modifier);
  S(gbm_bo_get_handle);
  S(gbm_bo_get_handle_for_plane);
  S(gbm_bo_get_device);
  S(gbm_bo_set_user_data);
  S(gbm_bo_get_user_data);
  S(gbm_bo_map);
  S(gbm_bo_unmap);
  S(gbm_bo_write);
  S(gbm_surface_create);
  S(gbm_surface_destroy);
  S(gbm_surface_lock_front_buffer);
  S(gbm_surface_release_buffer);
  S(gbm_surface_has_free_buffers);
#undef S
}

/* Mesa ABI: dummy@0, backend_desc@8, version@0x10, fd@0x14, name@0x18.
 * NVIDIA create_device fills fd/vtable and leaves name NULL. Chrome and
 * later Ozone paths call gbm_device_get_backend_name(); a NULL name is a
 * SIGSEGV as soon as the caller treats it as a C string. */
static const char k_nvidia_backend_name[] = "nvidia-drm";

static void ensure_mesa_device_name(struct gbm_device *d) {
  const char **name;
  if (!d)
    return;
  name = (const char **)((char *)d + 0x18);
  if (!*name)
    *name = k_nvidia_backend_name;
}

static struct gbm_device *mesa_create(int fd) {
  const char *prev = getenv("GBM_BACKEND");
  char *saved = prev ? strdup(prev) : NULL;
  setenv("GBM_BACKEND", "nvidia-drm", 1);
  struct gbm_device *d =
      real_gbm_create_device ? real_gbm_create_device(fd) : NULL;
  if (!d) {
    unsetenv("GBM_BACKEND");
    d = real_gbm_create_device ? real_gbm_create_device(fd) : NULL;
  }
  if (saved) {
    setenv("GBM_BACKEND", saved, 1);
    free(saved);
  } else {
    unsetenv("GBM_BACKEND");
  }
  if (d)
    ensure_mesa_device_name(d);
  return d;
}

static int open_nvidia_fallback(void) {
  const char *prefixes[] = {"/dev/dri/renderD", "/dev/dri/card", NULL};
  int i, n;
  for (i = 0; prefixes[i]; i++) {
    for (n = 0; n < 16; n++) {
      char path[64];
      int nfd;
      snprintf(path, sizeof(path), "%s%d", prefixes[i],
               prefixes[i][9] == 'r' ? 128 + n : n + 1);
      nfd = open(path, O_RDWR | O_CLOEXEC);
      if (nfd < 0)
        continue;
      if (is_nvidia_fd(nfd))
        return nfd;
      close(nfd);
    }
  }
  return -1;
}

struct gbm_device *gbm_create_device(int fd) {
  char driver[64];
  struct gbm_device *d = NULL;
  int nvidia;
  LOAD();
  load_minigbm();
  driver[0] = 0;
  drm_driver_name(fd, driver, sizeof(driver));
  nvidia = is_nvidia_fd(fd);
  glog("gbm-minigbm-compat: gbm_create_device enter fd=%d driver=%s nvidia=%d\n",
       fd, driver[0] ? driver : "?", nvidia);
  if (nvidia) {
    d = mesa_create(fd);
    if (d)
      track_set(d, BE_MESA);
  } else {
    /* Do not call minigbm here. Probe and Chrome both die in
     * gbm_create_device(amdgpu) with no create-exit log. */
    glog("gbm-minigbm-compat: skip minigbm create fd=%d driver=%s\n", fd,
         driver[0] ? driver : "?");
    d = NULL;
  }
  if (!d && nvidia) {
    int nfd = open_nvidia_fallback();
    if (nfd >= 0) {
      d = mesa_create(nfd);
      if (d) {
        track_set(d, BE_MESA);
        glog("gbm-minigbm-compat: gbm_create_device fd=%d driver=%s -> nvidia fallback\n",
             fd, driver);
      } else {
        close(nfd);
      }
    }
  }
  glog("gbm-minigbm-compat: gbm_create_device fd=%d driver=%s nvidia=%d -> %p\n",
       fd, driver[0] ? driver : "?", nvidia, (void *)d);
  return d;
}

void gbm_device_destroy(struct gbm_device *d) {
  int be;
  LOAD();
  if (!d)
    return;
  be = track_get(d);
  glog("gbm-minigbm-compat: gbm_device_destroy %p be=%d\n", (void *)d, be);
  if (be == BE_MINI) {
    if (mini_gbm_device_destroy)
      mini_gbm_device_destroy(d);
  } else if (real_gbm_device_destroy) {
    /* Mesa destroy saves backend_desc, calls NVIDIA destroy (dlclose libdrm
     * + free device), then dlclose(backend_desc->lib). That second dlclose
     * faults in ld-linux (python probe: segfault at 8). Drop backend_desc
     * so Mesa still runs the NVIDIA destructor and skips free_backend_desc. */
    *(void **)((char *)d + 0x8) = NULL;
    real_gbm_device_destroy(d);
  }
  track_del(d);
  glog("gbm-minigbm-compat: gbm_device_destroy done %p\n", (void *)d);
}
int gbm_device_get_fd(struct gbm_device *d) {
  LOAD();
  if (track_get(d) == BE_MINI)
    return mini_gbm_device_get_fd ? mini_gbm_device_get_fd(d) : -1;
  return real_gbm_device_get_fd ? real_gbm_device_get_fd(d) : -1;
}
const char *gbm_device_get_backend_name(struct gbm_device *d) {
  const char *name = NULL;
  LOAD();
  if (track_get(d) == BE_MINI)
    name = mini_gbm_device_get_backend_name
               ? mini_gbm_device_get_backend_name(d)
               : NULL;
  else {
    ensure_mesa_device_name(d);
    name = real_gbm_device_get_backend_name
               ? real_gbm_device_get_backend_name(d)
               : NULL;
  }
  if (!name)
    name = (track_get(d) == BE_MINI) ? "minigbm" : k_nvidia_backend_name;
  glog("gbm-minigbm-compat: gbm_device_get_backend_name %p -> %s\n", (void *)d,
       name);
  return name;
}
int gbm_device_is_format_supported(struct gbm_device *d, uint32_t f, uint32_t u) {
  LOAD();
  int ok = 0;
  uint32_t mapped = u;
  if (track_get(d) == BE_MINI)
    ok = mini_gbm_device_is_format_supported
             ? mini_gbm_device_is_format_supported(d, f, u)
             : 0;
  else {
    mapped = cros_to_mesa_usage(u);
    ok = real_gbm_device_is_format_supported
             ? real_gbm_device_is_format_supported(d, f, mapped)
             : 0;
  }
  /* Mesa GBM on nvidia-drm often rejects SCANOUT before Ozone ever calls
   * gbm_bo_create — that yields "Failed to create scanout buffer" during
   * Test-modeset, so Chrome never binds controller_ / pageflips. Our create
   * path already allocates XR24/AR24 scanout via the NVIDIA backend. */
  if (!ok) {
    switch (f) {
    case 0x34325258: /* DRM_FORMAT_XR24 */
    case 0x34325241: /* DRM_FORMAT_AR24 */
    case 0x34324258: /* DRM_FORMAT_XB24 */
    case 0x34324241: /* DRM_FORMAT_AB24 */
      ok = 1;
      glog("gbm-minigbm-compat: is_format_supported override fmt=0x%x use=0x%x mapped=0x%x\n",
           f, u, mapped);
      break;
    default:
      break;
    }
  }
  if (g_format_logs++ < 64)
    glog("gbm-minigbm-compat: is_format_supported fmt=0x%x use=0x%x mapped=0x%x -> %d\n",
         f, u, mapped, ok);
  return ok;
}
int gbm_device_get_format_modifier_plane_count(struct gbm_device *d, uint32_t f,
                                               uint64_t m) {
  LOAD();
  if (track_get(d) == BE_MINI)
    return mini_gbm_device_get_format_modifier_plane_count
               ? mini_gbm_device_get_format_modifier_plane_count(d, f, m)
               : 1;
  return real_gbm_device_get_format_modifier_plane_count
             ? real_gbm_device_get_format_modifier_plane_count(d, f, m)
             : 1;
}

static void log_fail(const char *what, uint32_t w, uint32_t h, uint32_t f,
                     uint32_t u) {
  glog("gbm-minigbm-compat: %s failed %ux%u fmt=0x%x use=0x%x\n", what, w, h, f,
       u);
}

struct gbm_bo *gbm_bo_create(struct gbm_device *d, uint32_t w, uint32_t h,
                             uint32_t f, uint32_t u) {
  LOAD();
  if (track_get(d) == BE_MINI) {
    struct gbm_bo *bo =
        mini_gbm_bo_create ? mini_gbm_bo_create(d, w, h, f, u) : NULL;
    if (bo)
      track_set(bo, BE_MINI);
    return bo;
  }
  if (!real_gbm_bo_create)
    return NULL;
  /* Map ChromeOS TEXTURING/PROTECTED onto Mesa bits, then drop Mesa PROTECTED
   * (login FB). Prefer SCANOUT|RENDERING so NVIDIA GL can complete an FBO
   * (dumb → 0x8CD6). Do not force LINEAR — that broke SetCrtc. */
  uint32_t mapped = cros_to_mesa_usage(u);
  uint32_t base = mapped & ~MESA_GBM_BO_USE_PROTECTED;
  if (g_format_logs < 80)
    glog("gbm-minigbm-compat: nvidia-bo create %ux%u fmt=0x%x use=0x%x mapped=0x%x\n",
         w, h, f, u, mapped);
  uint32_t tries[] = {
      base | GBM_BO_USE_RENDERING | GBM_BO_USE_SCANOUT,
      GBM_BO_USE_RENDERING | GBM_BO_USE_SCANOUT,
      base | GBM_BO_USE_SCANOUT,
      base | GBM_BO_USE_LINEAR | GBM_BO_USE_RENDERING | GBM_BO_USE_SCANOUT,
      base,
  };
  for (unsigned i = 0; i < sizeof(tries) / sizeof(tries[0]); i++) {
    struct gbm_bo *bo = real_gbm_bo_create(d, w, h, f, tries[i]);
    if (bo) {
      track_set(bo, BE_MESA);
      glog("gbm-minigbm-compat: nvidia-bo ok %ux%u fmt=0x%x use=0x%x try=0x%x\n",
           w, h, f, u, tries[i]);
      return bo;
    }
  }
  log_fail("gbm_bo_create", w, h, f, u);
  return NULL;
}

struct gbm_bo *gbm_bo_create_with_modifiers(struct gbm_device *d, uint32_t w,
                                            uint32_t h, uint32_t f,
                                            const uint64_t *m, unsigned int n) {
  LOAD();
  struct gbm_bo *bo = NULL;
  if (track_get(d) == BE_MINI) {
    if (mini_gbm_bo_create_with_modifiers && m && n)
      bo = mini_gbm_bo_create_with_modifiers(d, w, h, f, m, n);
    if (!bo && mini_gbm_bo_create)
      bo = mini_gbm_bo_create(d, w, h, f, GBM_BO_USE_SCANOUT);
    if (bo)
      track_set(bo, BE_MINI);
    return bo;
  }
  /* Ozone TestAndSetLinearModifier passes LINEAR-only; NVIDIA scanout rejects
   * that. Skip straight to plain create (RENDERING|SCANOUT). */
  int linear_only = 0;
  if (m && n == 1 && m[0] == 0)
    linear_only = 1;
  if (!linear_only && real_gbm_bo_create_with_modifiers && m && n)
    bo = real_gbm_bo_create_with_modifiers(d, w, h, f, m, n);
  if (!bo)
    bo = gbm_bo_create(d, w, h, f,
                       GBM_BO_USE_RENDERING | GBM_BO_USE_SCANOUT);
  if (!bo)
    log_fail("gbm_bo_create_with_modifiers", w, h, f, 0);
  else {
    track_set(bo, BE_MESA);
    glog("gbm-minigbm-compat: nvidia-bo+mod ok %ux%u fmt=0x%x n=%u mod0=0x%llx%s\n",
         w, h, f, n, (unsigned long long)(m && n ? m[0] : 0),
         linear_only ? " linear-skip" : "");
  }
  return bo;
}

struct gbm_bo *gbm_bo_create_with_modifiers2(struct gbm_device *d, uint32_t w,
                                             uint32_t h, uint32_t f,
                                             const uint64_t *m, unsigned int n,
                                             uint32_t u) {
  LOAD();
  struct gbm_bo *bo = NULL;
  if (track_get(d) == BE_MINI) {
    if (mini_gbm_bo_create_with_modifiers2 && m && n)
      bo = mini_gbm_bo_create_with_modifiers2(d, w, h, f, m, n, u);
    if (!bo && mini_gbm_bo_create)
      bo = mini_gbm_bo_create(d, w, h, f, u);
    if (bo)
      track_set(bo, BE_MINI);
    return bo;
  }
  uint32_t u2 = (cros_to_mesa_usage(u) & ~MESA_GBM_BO_USE_PROTECTED) |
                GBM_BO_USE_RENDERING | GBM_BO_USE_SCANOUT;
  if (real_gbm_bo_create_with_modifiers2 && m && n)
    bo = real_gbm_bo_create_with_modifiers2(d, w, h, f, m, n, u2);
  if (!bo)
    bo = gbm_bo_create(d, w, h, f, u2);
  if (!bo)
    log_fail("gbm_bo_create_with_modifiers2", w, h, f, u);
  else {
    track_set(bo, BE_MESA);
    glog("gbm-minigbm-compat: nvidia-bo+mod2 ok %ux%u fmt=0x%x use=0x%x\n", w, h,
         f, u);
  }
  return bo;
}

struct gbm_bo *gbm_bo_import(struct gbm_device *d, uint32_t t, void *b,
                             uint32_t u) {
  LOAD();
  if (t == GBM_BO_IMPORT_FD_MODIFIER && b) {
    const struct gbm_import_fd_modifier_data *fd = b;
    if (fd->width == 16 && fd->height == 16 &&
        fd->modifier == DRM_FORMAT_MOD_INVALID) {
      struct gbm_bo *standin =
          gbm_bo_create(d, 16, 16, fd->format,
                        GBM_BO_USE_RENDERING | GBM_BO_USE_SCANOUT);
      if (standin) {
        if (g_import_fake_logs++ < 32)
          glog("gbm-minigbm-compat: reject 16x16 invalid-modifier buffer\n");
        return standin;
      }
    }
    if (fd->num_fds >= 1)
      wait_nvidia_dmabuf(fd->fds[0]);
  } else if (t == GBM_BO_IMPORT_FD && b) {
    const struct gbm_import_fd_data *fd = b;
    wait_nvidia_dmabuf(fd->fd);
  }
  if (track_get(d) == BE_MINI) {
    struct gbm_bo *bo =
        mini_gbm_bo_import ? mini_gbm_bo_import(d, t, b, u) : NULL;
    if (bo)
      track_set(bo, BE_MINI);
    return bo;
  }
  if (!real_gbm_bo_import)
    return NULL;
  /* ChromeOS CreateBufferWithModifiers verifies modifiers via create+import
   * with GBM_BO_USE_SCANOUT only. Mesa/NVIDIA reject FD_MODIFIER import here
   * (see gbm-compat: import FAILED type=21765) even when create succeeded —
   * Ozone then never binds controller_. Chrome destroys a successful import
   * immediately after the check, so a disposable stand-in BO is enough. */
  uint32_t mapped = cros_to_mesa_usage(u);
  struct gbm_bo *bo = real_gbm_bo_import(d, t, b, mapped);
  if (bo) {
    track_set(bo, BE_MESA);
    return bo;
  }
  uint32_t tries[] = {
      mapped | GBM_BO_USE_RENDERING | GBM_BO_USE_SCANOUT,
      GBM_BO_USE_RENDERING | GBM_BO_USE_SCANOUT,
      GBM_BO_USE_SCANOUT,
      0,
  };
  for (unsigned i = 0; i < sizeof(tries) / sizeof(tries[0]); i++) {
    if (tries[i] == mapped)
      continue;
    bo = real_gbm_bo_import(d, t, b, tries[i]);
    if (bo) {
      track_set(bo, BE_MESA);
      if (g_import_fake_logs++ < 8)
        glog("gbm-minigbm-compat: import ok type=%u use=0x%x mapped=0x%x->0x%x\n",
             t, u, mapped, tries[i]);
      return bo;
    }
  }
  if (t == GBM_BO_IMPORT_FD_MODIFIER && b) {
    const struct gbm_import_fd_modifier_data *fd = b;
    /* Steam sends a 16x16 buffer with DRM_FORMAT_MOD_INVALID beside every
     * real frame. Importing that dma-buf stalls Ash. */
    if (fd->width == 16 && fd->height == 16 &&
        fd->modifier == DRM_FORMAT_MOD_INVALID) {
      bo = gbm_bo_create(d, 16, 16, fd->format,
                         GBM_BO_USE_RENDERING | GBM_BO_USE_SCANOUT);
      if (bo) {
        track_set(bo, BE_MESA);
        if (g_import_fake_logs++ < 32)
          glog("gbm-minigbm-compat: reject 16x16 invalid-modifier buffer\n");
        return bo;
      }
    }
    /* NVIDIA rejects the modifier import Chrome uses for client buffers.
     * A blank stand-in BO makes the Steam window black. Import the dma-buf
     * itself before falling back to the verify-only stand-in. */
    if (fd->num_fds >= 1 && fd->fds[0] >= 0) {
      struct gbm_import_fd_modifier_data with_mod = *fd;
      wait_nvidia_dmabuf(fd->fds[0]);
      bo = real_gbm_bo_import(d, GBM_BO_IMPORT_FD_MODIFIER, &with_mod,
                              GBM_BO_USE_RENDERING | GBM_BO_USE_SCANOUT);
      if (bo) {
        track_set(bo, BE_MESA);
        remember_client_handle(bo, fd->width, fd->height);
        if (g_import_fake_logs++ < 32)
          glog("gbm-minigbm-compat: import MOD-OK %ux%u fmt=0x%x "
               "mod=0x%llx\n",
               fd->width, fd->height, fd->format,
               (unsigned long long)fd->modifier);
        return bo;
      }
      struct gbm_import_fd_data plain = {
          .fd = fd->fds[0],
          .width = fd->width,
          .height = fd->height,
          .stride = (uint32_t)fd->strides[0],
          .format = fd->format,
      };
      if (plain.stride == 0 && fd->width > 0) {
        plain.stride = fd->width * 4;
        glog("gbm-minigbm-compat: repaired stride 0 -> %u for %ux%u\n",
             plain.stride, fd->width, fd->height);
      }
      uint32_t fd_tries[] = {
          GBM_BO_USE_RENDERING | GBM_BO_USE_SCANOUT,
          GBM_BO_USE_RENDERING,
          0,
      };
      for (unsigned i = 0; i < sizeof(fd_tries) / sizeof(fd_tries[0]); i++) {
        bo = real_gbm_bo_import(d, GBM_BO_IMPORT_FD, &plain, fd_tries[i]);
        if (bo) {
          track_set(bo, BE_MESA);
          remember_client_handle(bo, fd->width, fd->height);
          if (g_import_fake_logs++ < 32)
            glog("gbm-minigbm-compat: import FD-OK %ux%u fmt=0x%x stride=%u "
                 "mod=0x%llx use=0x%x\n",
                 fd->width, fd->height, fd->format, plain.stride,
                 (unsigned long long)fd->modifier, fd_tries[i]);
          return bo;
        }
      }
    }
    uint32_t w = fd->width ? fd->width : 1;
    uint32_t h = fd->height ? fd->height : 1;
    bo = gbm_bo_create(d, w, h, fd->format,
                       GBM_BO_USE_RENDERING | GBM_BO_USE_SCANOUT);
    if (bo) {
      if (g_import_fake_logs++ < 32)
        glog("gbm-minigbm-compat: import FAKE-OK verify %ux%u fmt=0x%x "
             "mod=0x%llx (Chrome destroys this BO)\n",
             w, h, fd->format, (unsigned long long)fd->modifier);
      return bo;
    }
  }
  if (g_import_fail_logs++ < 8)
    glog("gbm-minigbm-compat: import FAILED type=%u use=0x%x mapped=0x%x\n", t, u,
         mapped);
  return NULL;
}
void gbm_bo_destroy(struct gbm_bo *bo) {
  LOAD();
  if (track_get(bo) == BE_MINI) {
    if (mini_gbm_bo_destroy)
      mini_gbm_bo_destroy(bo);
  } else if (real_gbm_bo_destroy) {
    real_gbm_bo_destroy(bo);
  }
  track_del(bo);
}
uint32_t gbm_bo_get_width(struct gbm_bo *bo) {
  LOAD();
  if (track_get(bo) == BE_MINI)
    return mini_gbm_bo_get_width ? mini_gbm_bo_get_width(bo) : 0;
  return real_gbm_bo_get_width ? real_gbm_bo_get_width(bo) : 0;
}
uint32_t gbm_bo_get_height(struct gbm_bo *bo) {
  LOAD();
  if (track_get(bo) == BE_MINI)
    return mini_gbm_bo_get_height ? mini_gbm_bo_get_height(bo) : 0;
  return real_gbm_bo_get_height ? real_gbm_bo_get_height(bo) : 0;
}
uint32_t gbm_bo_get_stride(struct gbm_bo *bo) {
  LOAD();
  if (track_get(bo) == BE_MINI)
    return mini_gbm_bo_get_stride ? mini_gbm_bo_get_stride(bo) : 0;
  return real_gbm_bo_get_stride ? real_gbm_bo_get_stride(bo) : 0;
}
uint32_t gbm_bo_get_stride_for_plane(struct gbm_bo *bo, int p) {
  LOAD();
  if (track_get(bo) == BE_MINI)
    return mini_gbm_bo_get_stride_for_plane
               ? mini_gbm_bo_get_stride_for_plane(bo, p)
               : 0;
  return real_gbm_bo_get_stride_for_plane ? real_gbm_bo_get_stride_for_plane(bo, p)
                                          : 0;
}
uint32_t gbm_bo_get_format(struct gbm_bo *bo) {
  LOAD();
  if (track_get(bo) == BE_MINI)
    return mini_gbm_bo_get_format ? mini_gbm_bo_get_format(bo) : 0;
  return real_gbm_bo_get_format ? real_gbm_bo_get_format(bo) : 0;
}
uint32_t gbm_bo_get_bpp(struct gbm_bo *bo) {
  LOAD();
  if (track_get(bo) == BE_MINI)
    return mini_gbm_bo_get_bpp ? mini_gbm_bo_get_bpp(bo) : 0;
  return real_gbm_bo_get_bpp ? real_gbm_bo_get_bpp(bo) : 0;
}
uint32_t gbm_bo_get_offset(struct gbm_bo *bo, int p) {
  LOAD();
  if (track_get(bo) == BE_MINI)
    return mini_gbm_bo_get_offset ? mini_gbm_bo_get_offset(bo, p) : 0;
  return real_gbm_bo_get_offset ? real_gbm_bo_get_offset(bo, p) : 0;
}
uint32_t gbm_bo_get_plane_count(struct gbm_bo *bo) {
  LOAD();
  if (track_get(bo) == BE_MINI)
    return mini_gbm_bo_get_plane_count ? mini_gbm_bo_get_plane_count(bo) : 1;
  return real_gbm_bo_get_plane_count ? real_gbm_bo_get_plane_count(bo) : 1;
}
int gbm_bo_get_fd(struct gbm_bo *bo) {
  LOAD();
  if (track_get(bo) == BE_MINI)
    return mini_gbm_bo_get_fd ? mini_gbm_bo_get_fd(bo) : -1;
  return real_gbm_bo_get_fd ? real_gbm_bo_get_fd(bo) : -1;
}
int gbm_bo_get_fd_for_plane(struct gbm_bo *bo, int p) {
  LOAD();
  if (track_get(bo) == BE_MINI)
    return mini_gbm_bo_get_fd_for_plane ? mini_gbm_bo_get_fd_for_plane(bo, p)
                                        : -1;
  return real_gbm_bo_get_fd_for_plane ? real_gbm_bo_get_fd_for_plane(bo, p) : -1;
}
int gbm_bo_get_plane_fd(struct gbm_bo *bo, size_t p) {
  return gbm_bo_get_fd_for_plane(bo, (int)p);
}
uint32_t gbm_bo_get_plane_size(struct gbm_bo *bo, size_t p) {
  uint32_t stride = gbm_bo_get_stride_for_plane(bo, (int)p);
  uint32_t height = gbm_bo_get_height(bo);
  if (p > 0)
    height = (height + 1) / 2;
  return stride * height;
}
uint64_t gbm_bo_get_modifier(struct gbm_bo *bo) {
  LOAD();
  if (track_get(bo) == BE_MINI)
    return mini_gbm_bo_get_modifier ? mini_gbm_bo_get_modifier(bo) : 0;
  return real_gbm_bo_get_modifier ? real_gbm_bo_get_modifier(bo) : 0;
}
gbm_bo_handle gbm_bo_get_handle(struct gbm_bo *bo) {
  gbm_bo_handle z = {0};
  LOAD();
  if (track_get(bo) == BE_MINI)
    return mini_gbm_bo_get_handle ? mini_gbm_bo_get_handle(bo) : z;
  return real_gbm_bo_get_handle ? real_gbm_bo_get_handle(bo) : z;
}
gbm_bo_handle gbm_bo_get_handle_for_plane(struct gbm_bo *bo, int p) {
  gbm_bo_handle z = {0};
  LOAD();
  if (track_get(bo) == BE_MINI)
    return mini_gbm_bo_get_handle_for_plane
               ? mini_gbm_bo_get_handle_for_plane(bo, p)
               : z;
  return real_gbm_bo_get_handle_for_plane ? real_gbm_bo_get_handle_for_plane(bo, p)
                                          : z;
}
struct gbm_device *gbm_bo_get_device(struct gbm_bo *bo) {
  LOAD();
  if (track_get(bo) == BE_MINI)
    return mini_gbm_bo_get_device ? mini_gbm_bo_get_device(bo) : NULL;
  return real_gbm_bo_get_device ? real_gbm_bo_get_device(bo) : NULL;
}
void gbm_bo_set_user_data(struct gbm_bo *bo, void *data,
                          void (*destroy)(struct gbm_bo *, void *)) {
  LOAD();
  if (track_get(bo) == BE_MINI) {
    if (mini_gbm_bo_set_user_data)
      mini_gbm_bo_set_user_data(bo, data, destroy);
    return;
  }
  if (real_gbm_bo_set_user_data)
    real_gbm_bo_set_user_data(bo, data, destroy);
}
void *gbm_bo_get_user_data(struct gbm_bo *bo) {
  LOAD();
  if (track_get(bo) == BE_MINI)
    return mini_gbm_bo_get_user_data ? mini_gbm_bo_get_user_data(bo) : NULL;
  return real_gbm_bo_get_user_data ? real_gbm_bo_get_user_data(bo) : NULL;
}
void *gbm_bo_map(struct gbm_bo *bo, uint32_t x, uint32_t y, uint32_t w, uint32_t h,
                 uint32_t flags, uint32_t *stride, void **map_data) {
  LOAD();
  if (track_get(bo) == BE_MINI)
    return mini_gbm_bo_map
               ? mini_gbm_bo_map(bo, x, y, w, h, flags, stride, map_data)
               : NULL;
  return real_gbm_bo_map ? real_gbm_bo_map(bo, x, y, w, h, flags, stride, map_data)
                         : NULL;
}
void gbm_bo_unmap(struct gbm_bo *bo, void *map_data) {
  LOAD();
  if (track_get(bo) == BE_MINI) {
    if (mini_gbm_bo_unmap)
      mini_gbm_bo_unmap(bo, map_data);
    return;
  }
  if (real_gbm_bo_unmap)
    real_gbm_bo_unmap(bo, map_data);
}
int gbm_bo_write(struct gbm_bo *bo, const void *buf, size_t count) {
  LOAD();
  if (track_get(bo) == BE_MINI)
    return mini_gbm_bo_write ? mini_gbm_bo_write(bo, buf, count) : -1;
  return real_gbm_bo_write ? real_gbm_bo_write(bo, buf, count) : -1;
}
struct gbm_surface *gbm_surface_create(struct gbm_device *d, uint32_t w, uint32_t h,
                                       uint32_t f, uint32_t u) {
  struct gbm_surface *s = NULL;
  LOAD();
  if (track_get(d) == BE_MINI)
    s = mini_gbm_surface_create ? mini_gbm_surface_create(d, w, h, f, u) : NULL;
  else
    s = real_gbm_surface_create ? real_gbm_surface_create(d, w, h, f, u) : NULL;
  if (s)
    track_set(s, track_get(d));
  return s;
}
void gbm_surface_destroy(struct gbm_surface *s) {
  LOAD();
  if (track_get(s) == BE_MINI) {
    if (mini_gbm_surface_destroy)
      mini_gbm_surface_destroy(s);
  } else if (real_gbm_surface_destroy) {
    real_gbm_surface_destroy(s);
  }
  track_del(s);
}
struct gbm_bo *gbm_surface_lock_front_buffer(struct gbm_surface *s) {
  struct gbm_bo *bo = NULL;
  LOAD();
  if (track_get(s) == BE_MINI)
    bo = mini_gbm_surface_lock_front_buffer
             ? mini_gbm_surface_lock_front_buffer(s)
             : NULL;
  else
    bo = real_gbm_surface_lock_front_buffer
             ? real_gbm_surface_lock_front_buffer(s)
             : NULL;
  if (bo)
    track_set(bo, track_get(s));
  return bo;
}
void gbm_surface_release_buffer(struct gbm_surface *s, struct gbm_bo *bo) {
  LOAD();
  if (track_get(s) == BE_MINI) {
    if (mini_gbm_surface_release_buffer)
      mini_gbm_surface_release_buffer(s, bo);
  } else if (real_gbm_surface_release_buffer) {
    real_gbm_surface_release_buffer(s, bo);
  }
  track_del(bo);
}
int gbm_surface_has_free_buffers(struct gbm_surface *s) {
  LOAD();
  if (track_get(s) == BE_MINI)
    return mini_gbm_surface_has_free_buffers
               ? mini_gbm_surface_has_free_buffers(s)
               : 0;
  return real_gbm_surface_has_free_buffers ? real_gbm_surface_has_free_buffers(s)
                                           : 0;
}
