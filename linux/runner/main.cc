#include "desktop_session.h"
#include "my_application.h"

int main(int argc, char** argv) {
  if (!prepare_desktop_session()) return 1;
  g_autoptr(MyApplication) app = my_application_new();
  if (!gtk_init_check(nullptr, nullptr)) {
    g_printerr("SM 远程：无法连接图形桌面，请检查 DISPLAY、XAUTHORITY、"
               "WAYLAND_DISPLAY 和 XDG_RUNTIME_DIR。\n");
    return 1;
  }
  return g_application_run(G_APPLICATION(app), argc, argv);
}
