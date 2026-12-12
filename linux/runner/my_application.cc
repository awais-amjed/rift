#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#include <locale.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"
#include "call_clip/call_clip.h"
#include "noise_filter/noise_filter.h"
#include "seen_watch.h"
#include "single_instance.h"
#include "stream_texture.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Whether Rift was started at sign-in to stay in the tray: LoginLaunch puts
// `--minimized` in the autostart entry when the person asked for that.
static gboolean started_minimized(MyApplication* self) {
  for (char** arg = self->dart_entrypoint_arguments; arg && *arg; arg++) {
    if (g_strcmp0(*arg, "--minimized") == 0) return TRUE;
  }
  return FALSE;
}

// Called when first Flutter frame received. A minimized start never shows
// the window; the tray's Show Rift does, through window_manager.
static void first_frame_cb(MyApplication* self, FlView* view) {
  if (started_minimized(self)) return;
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Asks the view and everything in it to lay out again, at the size it has.
static void queue_resize_all(GtkWidget* widget, gpointer) {
  gtk_widget_queue_resize(widget);
  if (GTK_IS_CONTAINER(widget)) {
    gtk_container_forall(GTK_CONTAINER(widget), queue_resize_all, nullptr);
  }
}

// Brings the picture back when the window is shown from the tray.
//
// Flutter 3.50 draws on Wayland into a subsurface of the window's surface
// (fl_view_renderer_subsurface.cc). Hiding the window destroys that surface,
// and Flutter moves to the new one when its widget is mapped or resized. GTK
// maps the view before the window has its new surface, though, so Flutter
// finds none, and nothing looks again until the next resize: the window came
// back black until it was dragged to a new size (Nov 14 2026, GNOME on
// Wayland). By map-event the surface exists, and a layout at the same size is
// the resize Flutter needs. Harmless anywhere else; drop it once Flutter
// rechecks the surface itself.
static gboolean window_mapped_cb(GtkWidget* window, GdkEvent*, FlView* view) {
  queue_resize_all(GTK_WIDGET(view), nullptr);
  return FALSE;
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // Use a header bar when running in GNOME as this is the common style used
  // by applications and is the setup most users will be using (e.g. Ubuntu
  // desktop).
  // If running on X and not using GNOME then just use a traditional title bar
  // in case the window manager does more exotic layout, e.g. tiling.
  // If running on Wayland assume the header bar will work (may need changing
  // if future cases occur).
  gboolean use_header_bar = TRUE;
#ifdef GDK_WINDOWING_X11
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    if (g_strcmp0(wm_name, "GNOME Shell") != 0) {
      use_header_bar = FALSE;
    }
  }
#endif
  // Rift draws its own title bar, so GTK's is set up and kept hidden: a
  // hidden header bar keeps GTK's own shadow and resize edges, and without
  // one the window goes undecorated. Here rather than through window_manager:
  // nativeapi hides a title bar by drawing a shadow margin of its own inside
  // the window, which it then counts differently when setting the size than
  // when reading it, so the window grew or shrank at every start.
  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_header_bar_set_title(header_bar, "Rift");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
    gtk_widget_hide(GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, "Rift");
    gtk_window_set_decorated(window, FALSE);
  }

  gtk_window_set_default_size(window, 1280, 720);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  // The smallest the window can be dragged to: K.windowMinWidth and
  // K.windowMinHeight in lib/data/constants.dart, which keep the two in step.
  // Set here rather than through window_manager's setMinimumSize, because GTK
  // recomputes the window's geometry hints on every resize and drops that one;
  // a size request on the view is part of what it recomputes them from.
  gtk_widget_set_size_request(GTK_WIDGET(view), 400, 520);
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  g_signal_connect(window, "map-event", G_CALLBACK(window_mapped_cb), view);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  rift::WatchSeen(window, view);
  rift::ListenForLaunches(window, view);
  rift::InstallNoiseFilter();
  rift::InstallCallClip();
  rift::InstallStreamTextures(view);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  // A second launch on this profile shows the running copy instead.
  if (!rift::AcquireSingleInstance(self->dart_entrypoint_arguments)) {
    *exit_status = 0;
    return TRUE;
  }

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);

  // GTK's startup has just applied the user's locale to the whole C library,
  // number format included. C code that writes numbers for a machine to read
  // then writes them in the user's format: WebRTC's stats report wrote
  // `1,25` under pt_BR, the JSON did not parse, and a screen share crashed
  // Rift (reported Dec 11 2026, LiveKit's Rust SDK unwrapped the parse).
  // Only the number format goes back to C, here before the engine or any
  // WebRTC thread starts: GTK's language, dates and text stay the user's,
  // and Dart formats numbers itself.
  setlocale(LC_NUMERIC, "C");
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
