#include "desktop_session.h"

#include <X11/Xauth.h>
#include <gio/gio.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>
#include <xcb/xcb.h>

#include <algorithm>
#include <cstring>
#include <string>
#include <vector>

namespace {

bool has_env(const char* name) {
  const char* value = g_getenv(name);
  return value && *value;
}

bool owned_file(const std::string& path, mode_t type) {
  struct stat info;
  return !path.empty() && path[0] == '/' && lstat(path.c_str(), &info) == 0 &&
         info.st_uid == getuid() && (info.st_mode & S_IFMT) == type &&
         !(info.st_mode & (type == S_IFDIR ? 0077 : 0022));
}

// A socket file can survive a crashed desktop. Check the live peer as well as
// the directory entry; only Xorg may run as root on behalf of the user.
bool live_socket(const std::string& path, ucred* peer, bool allow_root = false) {
  struct stat info;
  sockaddr_un address = {};
  if (path.size() >= sizeof(address.sun_path) ||
      lstat(path.c_str(), &info) != 0 || !S_ISSOCK(info.st_mode) ||
      (info.st_uid != getuid() && !(allow_root && info.st_uid == 0))) {
    return false;
  }
  int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
  if (fd < 0) return false;
  address.sun_family = AF_UNIX;
  memcpy(address.sun_path, path.c_str(), path.size() + 1);
  socklen_t size = sizeof(*peer);
  const bool ok =
      connect(fd, reinterpret_cast<sockaddr*>(&address), sizeof(address)) == 0 &&
      getsockopt(fd, SOL_SOCKET, SO_PEERCRED, peer, &size) == 0 &&
      peer->uid == info.st_uid;
  close(fd);
  return ok;
}

std::vector<std::string> numbered_entries(const std::string& dir,
                                          const char* prefix) {
  std::vector<std::string> names;
  g_autoptr(GDir) entries = g_dir_open(dir.c_str(), 0, nullptr);
  if (!entries) return names;
  const size_t length = strlen(prefix);
  while (const char* name = g_dir_read_name(entries)) {
    if (!g_str_has_prefix(name, prefix)) continue;
    const char* suffix = name + length;
    if (*suffix && !suffix[strspn(suffix, "0123456789")]) {
      names.emplace_back(name);
    }
  }
  std::sort(names.begin(), names.end(), [](const auto& a, const auto& b) {
    return a.size() == b.size() ? a < b : a.size() < b.size();
  });
  return names;
}

// Xorg and Xvfb may use a private cookie file outside the runtime directory.
// Read only the connected user's server arguments, never a shell startup file
// or an unrelated process's environment.
std::string server_authority(const ucred& peer) {
  if (peer.uid != getuid()) return {};
  const auto path = "/proc/" + std::to_string(peer.pid) + "/cmdline";
  g_autofree char* args = nullptr;
  gsize size = 0;
  if (!g_file_get_contents(path.c_str(), &args, &size, nullptr)) return {};
  for (const char* p = args; p < args + size; p += strlen(p) + 1) {
    if (strcmp(p, "-auth") == 0 && p + sizeof("-auth") < args + size) {
      return p + sizeof("-auth");
    }
  }
  return {};
}

bool can_open_x11(const std::string& display, uid_t owner) {
  // A root-owned Xorg might belong to a greeter or another login. Even if
  // access control is disabled there, require a cookie for this display.
  if (owner != getuid()) {
    if (!has_env("XAUTHORITY") || !owned_file(g_getenv("XAUTHORITY"), S_IFREG)) {
      return false;
    }
    const char* host = g_get_host_name();
    constexpr char protocol[] = "MIT-MAGIC-COOKIE-1";
    Xauth* auth = XauGetAuthByAddr(FamilyLocal, strlen(host), host,
                                   display.size() - 1, display.c_str() + 1,
                                   sizeof(protocol) - 1, protocol);
    if (!auth) return false;
    XauDisposeAuth(auth);
  }
  xcb_connection_t* connection = xcb_connect(display.c_str(), nullptr);
  bool ok = xcb_connection_has_error(connection) == 0;
  xcb_disconnect(connection);
  return ok;
}

bool find_x11(const std::string& runtime) {
  std::string requested = has_env("DISPLAY") ? g_getenv("DISPLAY") : "";
  // The screen suffix in :N.S does not change the socket or cookie.
  requested = requested.substr(0, requested.find('.'));
  const bool explicit_auth = has_env("XAUTHORITY");
  std::vector<std::string> authorities;
  if (!explicit_auth) {
    if (!runtime.empty()) {
      authorities.push_back(runtime + "/gdm/Xauthority");
      // With socket activation the peer may be the compositor, not Xwayland.
      g_autoptr(GDir) entries = g_dir_open(runtime.c_str(), 0, nullptr);
      if (entries) {
        while (const char* name = g_dir_read_name(entries)) {
          if (g_str_has_prefix(name, "xauth_") ||
              g_str_has_prefix(name, ".mutter-Xwaylandauth.")) {
            authorities.push_back(runtime + "/" + name);
          }
        }
      }
    }
    authorities.emplace_back(std::string(g_get_home_dir()) + "/.Xauthority");
  }

  for (const auto& name : numbered_entries("/tmp/.X11-unix", "X")) {
    const auto display = ":" + name.substr(1);
    if (!requested.empty() && display != requested) continue;
    ucred peer;
    if (!live_socket("/tmp/.X11-unix/" + name, &peer, true)) continue;
    bool found = false;
    if (!explicit_auth) {
      authorities.push_back(server_authority(peer));
      for (auto it = authorities.rbegin(); it != authorities.rend(); ++it) {
        if (!owned_file(*it, S_IFREG)) continue;
        g_setenv("XAUTHORITY", it->c_str(), TRUE);
        if (can_open_x11(display, peer.uid)) {
          found = true;
          break;
        }
        g_unsetenv("XAUTHORITY");
      }
      authorities.pop_back();
    }
    if (!found && (peer.uid == getuid() || explicit_auth)) {
      found = can_open_x11(display, peer.uid);
    }
    if (found) {
      if (requested.empty()) g_setenv("DISPLAY", display.c_str(), TRUE);
      return true;
    }
  }
  return false;
}

}  // namespace

bool prepare_desktop_session() {
  std::string runtime = has_env("XDG_RUNTIME_DIR")
                            ? g_getenv("XDG_RUNTIME_DIR")
                            : "/run/user/" + std::to_string(getuid());
  ucred peer;
  if (owned_file(runtime, S_IFDIR)) {
    if (!has_env("XDG_RUNTIME_DIR")) {
      g_setenv("XDG_RUNTIME_DIR", runtime.c_str(), TRUE);
    }
    const auto bus = runtime + "/bus";
    if (!has_env("DBUS_SESSION_BUS_ADDRESS") && live_socket(bus, &peer)) {
      g_autofree char* escaped = g_dbus_address_escape_value(bus.c_str());
      const auto address = std::string("unix:path=") + escaped;
      g_setenv("DBUS_SESSION_BUS_ADDRESS", address.c_str(), TRUE);
    }
  } else {
    runtime.clear();
  }

  // Respect explicit displays, including SSH X forwarding and inherited FDs.
  if (has_env("DISPLAY")) {
    if (*g_getenv("DISPLAY") == ':' && !has_env("XAUTHORITY")) {
      find_x11(runtime);
    }
    return true;
  }
  if (has_env("WAYLAND_DISPLAY") || has_env("WAYLAND_SOCKET")) return true;

  if (!runtime.empty()) {
    for (const auto& name : numbered_entries(runtime, "wayland-")) {
      if (live_socket(runtime + "/" + name, &peer)) {
        g_setenv("WAYLAND_DISPLAY", name.c_str(), TRUE);
        break;
      }
    }
  }
  // Export Xwayland too: the host and other children may use a different
  // display backend than GTK. An SSH login normally starts out as type tty.
  const bool x11 = find_x11(runtime);
  const bool wayland = has_env("WAYLAND_DISPLAY");
  if (!wayland && !x11) {
    g_printerr("SM 远程：未找到当前用户可用的本地图形桌面。请先登录桌面，或指定 "
               "DISPLAY 和 XAUTHORITY 或 WAYLAND_DISPLAY。\n");
    return false;
  }
  g_setenv("XDG_SESSION_TYPE", wayland ? "wayland" : "x11", TRUE);
  return true;
}
