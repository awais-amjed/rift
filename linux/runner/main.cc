#include <stdlib.h>
#include <string.h>

#include "my_application.h"

// A Wayland compositor started from a text console (sway or Hyprland run by
// hand) can leave XDG_SESSION_TYPE unset, or "tty". libwebrtc, Dart
// (HostPlatform) and Rust (capture_pw::on_wayland) all tell Wayland by it, and
// took such a session for X11: a share went through Xwayland's capturer and
// saw no Wayland window. Named here, before any thread starts, so all three
// read the same answer.
static void name_wayland_session() {
  const char* display = getenv("WAYLAND_DISPLAY");
  if (display == nullptr || *display == '\0') return;
  const char* type = getenv("XDG_SESSION_TYPE");
  if (type != nullptr && *type != '\0' && strcmp(type, "tty") != 0) return;
  setenv("XDG_SESSION_TYPE", "wayland", 1);
}

int main(int argc, char** argv) {
  name_wayland_session();
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
