#include <errno.h>
#include <fcntl.h>
#include <glib.h>
#include <sys/mman.h>
#include <unistd.h>

// The application is the trust anchor for its installer. Keep the checked
// bytes immutable across the polkit prompt, even for a writable tar install.
// Root need not be able to traverse the user's AppImage FUSE mount.
static int seal_installer() {
  g_autofree gchar* exe = g_file_read_link("/proc/self/exe", nullptr);
  if (!exe) return -1;
  g_autofree gchar* root = g_path_get_dirname(exe);
  g_autofree gchar* path =
      g_build_filename(root, "libexec", "sunshine", "sm-kms", nullptr);
  g_autofree gchar* bytes = nullptr;
  gsize size = 0;
  if (!g_file_get_contents(path, &bytes, &size, nullptr)) return -1;
  g_autofree gchar* digest = g_compute_checksum_for_data(
      G_CHECKSUM_SHA256, reinterpret_cast<guchar*>(bytes), size);
  if (g_strcmp0(digest, SM_KMS_SHA256) != 0) return -1;

  const int flags = MFD_CLOEXEC | MFD_ALLOW_SEALING;
  // MFD_EXEC was added in Linux 6.3. Older kernels reject the flag.
  constexpr int executable = 0x0010;
  int fd = memfd_create("sm-remote-kms", flags | executable);
  if (fd < 0 && errno == EINVAL) fd = memfd_create("sm-remote-kms", flags);
  if (fd < 0) return -1;
  if (write(fd, bytes, size) != static_cast<ssize_t>(size) ||
      fcntl(fd, F_ADD_SEALS, F_SEAL_WRITE | F_SEAL_GROW | F_SEAL_SHRINK |
                                 F_SEAL_SEAL) < 0) {
    close(fd);
    return -1;
  }
  return fd;
}

// Borrowed by Dart. The descriptor is private to this application instance
// and closes on exec. Both status and authorization use this exact image.
extern "C" __attribute__((visibility("default"))) int sm_kms_installer_fd() {
  static const int fd = seal_installer();
  return fd;
}
