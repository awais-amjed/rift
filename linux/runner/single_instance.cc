#include "single_instance.h"

#include <fcntl.h>
#include <gio/gunixsocketaddress.h>
#include <glib/gstdio.h>
#include <string.h>
#include <sys/file.h>
#include <unistd.h>
#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/gdkwayland.h>
#endif

namespace rift {
namespace {

// The longest activation token taken from a later launch.
constexpr gsize kTokenMax = 512;

// What a launch's first byte asks for: the window shown, or left as it is
// (the autostart entry's `--minimized`, firing after Rift was opened by hand).
constexpr char kShow = 's';
constexpr char kStayHidden = 'm';

// What the running copy answers: it has done that, or it is on its way out
// and the launch is to wait for it to go.
constexpr char kDone = 'k';
constexpr char kQuitting = 'q';

// How long a launch waits for a copy on its way out (TrayService.quit gives
// its work 3 s, and the engine then shuts down) before it gives up.
constexpr gint64 kWaitForQuitUs = 15 * G_TIME_SPAN_SECOND;
constexpr gulong kRetryUs = 100 * 1000;

// The running copy's listener. It answers until the process ends, so that a
// launch during a quit hears that it is one.
GSocketService* service = nullptr;
GtkWindow* listening_window = nullptr;
bool quitting = false;

// The lock only the copy that listens holds, for its life: it is the one
// that may take the socket's name. Without it two copies started together
// could both find nobody listening, and the second unlinked the first's
// socket and bound its own.
int lock_fd = -1;

// The profile Dart resolves (StorageNamespace.explicitProfile): RIFT_PROFILE,
// or failing that the last `--rift-profile=<name>`, which a profile copy's
// autostart entry carries with no environment.
const gchar* Profile(gchar** arguments) {
  const gchar* profile = g_getenv("RIFT_PROFILE");
  if (profile != nullptr && *profile != '\0') return profile;
  static constexpr char kFlag[] = "--rift-profile=";
  profile = nullptr;
  for (gchar** arg = arguments; arg && *arg; arg++) {
    if (g_str_has_prefix(*arg, kFlag) && (*arg)[sizeof kFlag - 1] != '\0') {
      profile = *arg + sizeof kFlag - 1;
    }
  }
  if (profile != nullptr) return profile;
#ifdef NDEBUG
  return "";
#else
  return "dev";
#endif
}

// `com.codingfries.rift.<profile>.sock` in the runtime directory, which only
// this user can reach.
gchar* SocketPath(gchar** arguments) {
  g_autofree gchar* name =
      g_strdup_printf("%s.%s.sock", APPLICATION_ID, Profile(arguments));
  g_strdelimit(name, "/", '_');
  return g_build_filename(g_get_user_runtime_dir(), name, nullptr);
}

bool StartedMinimized(gchar** arguments) {
  for (gchar** arg = arguments; arg && *arg; arg++) {
    if (g_strcmp0(*arg, "--minimized") == 0) return true;
  }
  return false;
}

// What the desktop gave this launch to bring a window forward with: GNOME
// on Wayland refuses focus to a window that asks without one.
const gchar* LaunchToken() {
  const gchar* token = g_getenv("XDG_ACTIVATION_TOKEN");
  if (token == nullptr || *token == '\0') token = g_getenv("DESKTOP_STARTUP_ID");
  return token != nullptr ? token : "";
}

enum class Answer {
  kHandedOver,
  // On its way out, or not answering yet: ask again.
  kWait,
  // Nothing listens at the address.
  kNobody,
};

// Asks the copy listening at |address| to show itself, or only whether there
// is one for a minimised launch.
Answer HandOver(GSocketAddress* address, bool minimized) {
  g_autoptr(GSocketClient) client = g_socket_client_new();
  g_socket_client_set_timeout(client, 2);
  g_autoptr(GError) error = nullptr;
  g_autoptr(GSocketConnection) connection = g_socket_client_connect(
      client, G_SOCKET_CONNECTABLE(address), nullptr, &error);
  if (connection == nullptr) {
    // A full backlog is a live copy, busy: its name is not taken from it.
    // Anything else (refused, no file) is nobody there.
    return g_error_matches(error, G_IO_ERROR, G_IO_ERROR_TIMED_OUT) ||
                   g_error_matches(error, G_IO_ERROR, G_IO_ERROR_WOULD_BLOCK)
               ? Answer::kWait
               : Answer::kNobody;
  }
  const gchar* token = LaunchToken();
  const char ask = minimized ? kStayHidden : kShow;
  GOutputStream* out = g_io_stream_get_output_stream(G_IO_STREAM(connection));
  g_output_stream_write_all(out, &ask, 1, nullptr, nullptr, nullptr);
  g_output_stream_write_all(out, token, strlen(token), nullptr, nullptr,
                            nullptr);
  // The end of the request, which the running copy reads up to.
  GSocket* socket = g_socket_connection_get_socket(connection);
  g_socket_shutdown(socket, FALSE, TRUE, nullptr);
  char answer = 0;
  gsize length = 0;
  const bool read = g_input_stream_read_all(
      g_io_stream_get_input_stream(G_IO_STREAM(connection)), &answer, 1,
      &length, nullptr, nullptr);
  g_io_stream_close(G_IO_STREAM(connection), nullptr, nullptr);
  // Closed with no answer: a copy from before the answer, which has done
  // what was asked.
  if (read && length == 0) return Answer::kHandedOver;
  return length == 1 && answer == kDone ? Answer::kHandedOver : Answer::kWait;
}

// Whether this process now holds the lock (or none could be made, in which
// case it goes on as it did without one).
bool TakeLock(const gchar* socket_path) {
  if (lock_fd >= 0) return true;
  g_autofree gchar* path = g_strconcat(socket_path, ".lock", nullptr);
  const int fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0600);
  if (fd < 0) return true;
  if (flock(fd, LOCK_EX | LOCK_NB) != 0) {
    close(fd);
    return false;
  }
  lock_fd = fd;
  return true;
}

void Show(GtkWindow* window, const gchar* token) {
  if (*token != '\0') {
#ifdef GDK_WINDOWING_WAYLAND
    GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
    if (GDK_IS_WAYLAND_DISPLAY(display)) {
      gdk_wayland_display_set_startup_notification_id(display, token);
    } else {
      gtk_window_set_startup_id(window, token);
    }
#else
    gtk_window_set_startup_id(window, token);
#endif
  }
  // Shows a window hidden in the tray as well as raising one behind others.
  gtk_window_present(window);
}

gboolean OnLaunch(GSocketService* /*service*/, GSocketConnection* connection,
                  GObject* /*source*/, gpointer /*data*/) {
  // The launch writes its request and ends it at once; one that does not is
  // given up on rather than left holding the UI thread.
  g_socket_set_timeout(g_socket_connection_get_socket(connection), 1);
  gchar request[kTokenMax + 2];
  gsize length = 0;
  g_input_stream_read_all(g_io_stream_get_input_stream(G_IO_STREAM(connection)),
                          request, kTokenMax + 1, &length, nullptr, nullptr);
  request[length] = '\0';
  const bool shown = !quitting && listening_window != nullptr;
  if (shown && length > 0 && request[0] != kStayHidden) {
    // A request from before the first byte is the token alone.
    const gchar* token = request[0] == kShow ? request + 1 : request;
    Show(listening_window, token);
  }
  const char answer = shown ? kDone : kQuitting;
  g_output_stream_write_all(
      g_io_stream_get_output_stream(G_IO_STREAM(connection)), &answer, 1,
      nullptr, nullptr, nullptr);
  return TRUE;
}

void OnWindowDestroyed(GtkWidget*, gpointer) {
  quitting = true;
  listening_window = nullptr;
}

void OnCall(FlMethodChannel*, FlMethodCall* call, gpointer) {
  g_autoptr(FlMethodResponse) response = nullptr;
  if (strcmp(fl_method_call_get_name(call), "quitting") == 0) {
    quitting = true;
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(call, response, nullptr);
}

}  // namespace

bool AcquireSingleInstance(gchar** arguments) {
  g_autofree gchar* path = SocketPath(arguments);
  g_autoptr(GSocketAddress) address = g_unix_socket_address_new(path);
  const bool minimized = StartedMinimized(arguments);
  const gint64 give_up = g_get_monotonic_time() + kWaitForQuitUs;
  while (true) {
    const Answer answer = HandOver(address, minimized);
    if (answer == Answer::kHandedOver) return false;
    // Nobody listens and nobody else is taking the name: this copy takes it.
    // A copy holding the lock is starting, and is listening in a moment.
    if (answer == Answer::kNobody && TakeLock(path)) break;
    if (g_get_monotonic_time() > give_up) {
      g_warning("Another Rift on this profile is running and does not answer");
      return false;
    }
    g_usleep(kRetryUs);
  }

  // A file left by a copy that did not exit cleanly would stop this one
  // listening; nothing listens on it, and the lock says nobody else will.
  g_unlink(path);
  service = g_socket_service_new();
  g_autoptr(GError) error = nullptr;
  if (!g_socket_listener_add_address(G_SOCKET_LISTENER(service), address,
                                     G_SOCKET_TYPE_STREAM,
                                     G_SOCKET_PROTOCOL_DEFAULT, nullptr,
                                     nullptr, &error)) {
    g_warning("A later launch will not reach this copy: %s", error->message);
    g_clear_object(&service);
    return true;
  }
  g_signal_connect(service, "incoming", G_CALLBACK(OnLaunch), nullptr);
  return true;
}

void ListenForLaunches(GtkWindow* window, FlView* view) {
  listening_window = window;
  g_signal_connect(window, "destroy", G_CALLBACK(OnWindowDestroyed), nullptr);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlMethodChannel* channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "rift/single_instance", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, OnCall, nullptr, nullptr);
}

}  // namespace rift
