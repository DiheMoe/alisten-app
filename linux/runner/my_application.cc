#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"
#include "tray_icon.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* window;
  FlMethodChannel* window_channel;
  TrayIcon* tray;
  gboolean minimize_to_tray_on_close;
  // The latest button press: where a move of the window starts from, and the
  // event GDK asks for to show the window menu.
  GdkEvent* last_press;
  guint press_signal;
  gulong press_hook;
  // The size of the window while it is not maximised, and whether it is
  // maximised, kept for the next launch. The position is not kept: Wayland
  // does not let a window place itself.
  gint window_width;
  gint window_height;
  gboolean window_maximized;
  gboolean window_state_changed;
  guint save_timeout;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static const gint kDefaultWidth = 1280;
static const gint kDefaultHeight = 840;
static const gint kMinWidth = 960;
static const gint kMinHeight = 600;
static const gint kMaxSide = 16384;
static const guint kSaveDelayMs = 500;
static const gint kPanelShare = 10;
static const gchar kWindowGroup[] = "window";
static const gchar kWindowChannel[] = "moe.dihe.alisten/window";

static gchar* window_state_path() {
  return g_build_filename(g_get_user_config_dir(), APPLICATION_ID,
                          "window.ini", nullptr);
}

static void load_window_state(MyApplication* self) {
  self->window_width = kDefaultWidth;
  self->window_height = kDefaultHeight;
  self->window_maximized = FALSE;

  g_autofree gchar* path = window_state_path();
  g_autoptr(GKeyFile) file = g_key_file_new();
  if (!g_key_file_load_from_file(file, path, G_KEY_FILE_NONE, nullptr)) {
    return;
  }
  const gint width = g_key_file_get_integer(file, kWindowGroup, "width", nullptr);
  const gint height =
      g_key_file_get_integer(file, kWindowGroup, "height", nullptr);
  if (width >= kMinWidth && width <= kMaxSide && height >= kMinHeight &&
      height <= kMaxSide) {
    self->window_width = width;
    self->window_height = height;
  }
  self->window_maximized =
      g_key_file_get_boolean(file, kWindowGroup, "maximized", nullptr);
}

static void save_window_state(MyApplication* self) {
  g_autofree gchar* path = window_state_path();
  g_autofree gchar* directory = g_path_get_dirname(path);
  if (g_mkdir_with_parents(directory, 0700) != 0) {
    return;
  }
  g_autoptr(GKeyFile) file = g_key_file_new();
  g_key_file_set_integer(file, kWindowGroup, "width", self->window_width);
  g_key_file_set_integer(file, kWindowGroup, "height", self->window_height);
  g_key_file_set_boolean(file, kWindowGroup, "maximized",
                         self->window_maximized);
  g_key_file_save_to_file(file, path, nullptr);
}

// The size is read once the window has settled, not as each size arrives: a
// window being maximised gets its new size before it is told it is maximised,
// and that size is not the one to come back to.
static void read_window_size(MyApplication* self) {
  if (self->window == nullptr || self->window_maximized) {
    return;
  }
  GdkWindow* gdk_window = gtk_widget_get_window(GTK_WIDGET(self->window));
  const int not_free = GDK_WINDOW_STATE_WITHDRAWN | GDK_WINDOW_STATE_MAXIMIZED |
                       GDK_WINDOW_STATE_FULLSCREEN | GDK_WINDOW_STATE_TILED;
  if (gdk_window == nullptr ||
      (gdk_window_get_state(gdk_window) & not_free) != 0) {
    return;
  }
  gint width = 0;
  gint height = 0;
  gtk_window_get_size(self->window, &width, &height);
  if (width != self->window_width || height != self->window_height) {
    self->window_width = width;
    self->window_height = height;
    self->window_state_changed = TRUE;
  }
}

static void save_changed_window_state(MyApplication* self) {
  read_window_size(self);
  if (self->window_state_changed) {
    self->window_state_changed = FALSE;
    save_window_state(self);
  }
}

static gboolean save_timeout_cb(gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  self->save_timeout = 0;
  save_changed_window_state(self);
  return G_SOURCE_REMOVE;
}

// The state is written shortly after it changes, not when the window closes:
// the end of a session, or a kill, closes no window.
static void schedule_save(MyApplication* self) {
  if (self->save_timeout != 0) {
    g_source_remove(self->save_timeout);
  }
  self->save_timeout = g_timeout_add(kSaveDelayMs, save_timeout_cb, self);
}

static gboolean window_configure_cb(GtkWidget* widget,
                                    GdkEventConfigure* event,
                                    gpointer user_data) {
  schedule_save(MY_APPLICATION(user_data));
  return FALSE;
}

static gboolean window_state_cb(GtkWidget* widget,
                                GdkEventWindowState* event,
                                gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  // A window hidden in the tray is still maximised or not, whatever its state
  // says while it is withdrawn.
  if ((event->new_window_state & GDK_WINDOW_STATE_WITHDRAWN) != 0) {
    return FALSE;
  }
  const gboolean maximized =
      (event->new_window_state & GDK_WINDOW_STATE_MAXIMIZED) != 0;
  if (maximized != self->window_maximized) {
    self->window_maximized = maximized;
    self->window_state_changed = TRUE;
    schedule_save(self);
    if (self->window_channel != nullptr) {
      g_autoptr(FlValue) value = fl_value_new_bool(maximized);
      fl_method_channel_invoke_method(self->window_channel, "maximizedChanged",
                                      value, nullptr, nullptr, nullptr);
    }
  }
  return FALSE;
}

// The work area of the largest monitor, and what the smallest one is sure to
// leave for a window. Wayland does not say how much of a monitor panels and
// docks take and gives the whole monitor as the work area; for the smallest
// one a share of each side is then left for them.
struct MonitorRoom {
  gint smallest_width;
  gint smallest_height;
  gint largest_width;
  gint largest_height;
};

static MonitorRoom monitor_room(GdkDisplay* display) {
  MonitorRoom room = {G_MAXINT, G_MAXINT, 0, 0};
  const gint count = gdk_display_get_n_monitors(display);
  for (gint i = 0; i < count; i++) {
    GdkMonitor* monitor = gdk_display_get_monitor(display, i);
    GdkRectangle whole;
    GdkRectangle usable;
    gdk_monitor_get_geometry(monitor, &whole);
    gdk_monitor_get_workarea(monitor, &usable);
    if (usable.width <= 0 || usable.height <= 0) {
      continue;
    }
    room.largest_width = MAX(room.largest_width, usable.width);
    room.largest_height = MAX(room.largest_height, usable.height);
    if (usable.width == whole.width && usable.height == whole.height) {
      usable.width -= whole.width / kPanelShare;
      usable.height -= whole.height / kPanelShare;
    }
    room.smallest_width = MIN(room.smallest_width, usable.width);
    room.smallest_height = MIN(room.smallest_height, usable.height);
  }
  if (room.largest_width == 0) {
    room.largest_width = G_MAXINT;
    room.largest_height = G_MAXINT;
  }
  return room;
}

// The smallest size is held to what the smallest monitor can show, or the
// bottom of the window would be out of reach there; which monitor the window
// is on is not known before it is shown. It is asked of the view and not of
// the window, whose own size takes in the shadow GTK draws around it.
static void apply_min_size(GtkWidget* view) {
  const MonitorRoom room = monitor_room(gtk_widget_get_display(view));
  gtk_widget_set_size_request(view, MIN(kMinWidth, room.smallest_width),
                              MIN(kMinHeight, room.smallest_height));
}

static void monitors_changed_cb(GdkScreen* screen, gpointer user_data) {
  apply_min_size(GTK_WIDGET(user_data));
}

// Runs before Flutter's own handler, which quits the app.
static gboolean window_delete_cb(GtkWidget* widget,
                                 GdkEvent* event,
                                 gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (!self->minimize_to_tray_on_close || !tray_icon_is_shown(self->tray)) {
    return FALSE;
  }
  gtk_widget_hide(widget);
  return TRUE;
}

static void window_destroy_cb(GtkWidget* widget, gpointer user_data) {
  MY_APPLICATION(user_data)->window = nullptr;
}

// A window is only given the focus for proof that the user asked: on Wayland
// a token from whoever holds the focus, on X11 the time of the click. The tray
// passes both along; GTK applies the token when the window is presented.
static void show_window(MyApplication* self,
                        const gchar* activation_token,
                        guint32 timestamp) {
  if (self->window == nullptr) {
    return;
  }
  // A window hidden while it was minimised is shown minimised again on X11.
  gtk_window_deiconify(self->window);
  if (activation_token != nullptr) {
    gtk_window_set_startup_id(self->window, activation_token);
  }
  gtk_window_present_with_time(self->window, timestamp);
}

static void tray_open_cb(const gchar* activation_token,
                         guint32 timestamp,
                         gpointer user_data) {
  show_window(MY_APPLICATION(user_data), activation_token, timestamp);
}

static void tray_quit_cb(gpointer user_data) {
  g_application_quit(G_APPLICATION(user_data));
}

static gchar* tray_icon_path() {
  g_autofree gchar* executable = g_file_read_link("/proc/self/exe", nullptr);
  if (executable == nullptr) {
    return nullptr;
  }
  g_autofree gchar* directory = g_path_get_dirname(executable);
  return g_build_filename(directory, "data", APPLICATION_ID ".png", nullptr);
}

static gboolean button_press_hook(GSignalInvocationHint* hint,
                                  guint n_param_values,
                                  const GValue* param_values,
                                  gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  GdkEvent* event = static_cast<GdkEvent*>(g_value_get_boxed(&param_values[1]));
  if (event != nullptr && event->type == GDK_BUTTON_PRESS) {
    g_clear_pointer(&self->last_press, gdk_event_free);
    self->last_press = gdk_event_copy(event);
  }
  return TRUE;
}

// The compositor keeps the pointer for a move or for the window menu and the
// release never arrives. Flutter is told of it here, or it would take the
// button for held and ignore the next press.
static void release_last_press(MyApplication* self) {
  GdkEvent* release = gdk_event_copy(self->last_press);
  release->type = GDK_BUTTON_RELEASE;
  gtk_main_do_event(release);
  gdk_event_free(release);
}

static void start_dragging(MyApplication* self) {
  if (self->window == nullptr || self->last_press == nullptr) {
    return;
  }
  const GdkEventButton* press = &self->last_press->button;
  gtk_window_begin_move_drag(self->window, press->button,
                             static_cast<gint>(press->x_root),
                             static_cast<gint>(press->y_root), press->time);
  release_last_press(self);
}

static void show_window_menu(MyApplication* self) {
  if (self->window == nullptr || self->last_press == nullptr) {
    return;
  }
  GdkWindow* gdk_window = gtk_widget_get_window(GTK_WIDGET(self->window));
  if (gdk_window_show_window_menu(gdk_window, self->last_press)) {
    release_last_press(self);
  }
}

static void window_method_call_cb(FlMethodChannel* channel,
                                  FlMethodCall* method_call,
                                  gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (g_str_equal(method, "setMinimizeToTrayOnClose")) {
    if (fl_value_get_type(args) == FL_VALUE_TYPE_BOOL) {
      self->minimize_to_tray_on_close = fl_value_get_bool(args);
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    } else {
      response = FL_METHOD_RESPONSE(fl_method_error_response_new(
          "INVALID_ARGUMENT", "Expected a boolean", nullptr));
    }
  } else if (g_str_equal(method, "isTrayAvailable")) {
    g_autoptr(FlValue) shown =
        fl_value_new_bool(tray_icon_is_shown(self->tray));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(shown));
  } else if (g_str_equal(method, "isMaximized")) {
    // What the window is about to be while it is not shown yet.
    g_autoptr(FlValue) maximized = fl_value_new_bool(self->window_maximized);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(maximized));
  } else if (self->window == nullptr) {
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_str_equal(method, "showWindow")) {
    show_window(self, nullptr, GDK_CURRENT_TIME);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_str_equal(method, "startDragging")) {
    start_dragging(self);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_str_equal(method, "showSystemMenu")) {
    show_window_menu(self);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_str_equal(method, "minimizeWindow")) {
    gtk_window_iconify(self->window);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_str_equal(method, "toggleMaximize")) {
    if (gtk_window_is_maximized(self->window)) {
      gtk_window_unmaximize(self->window);
    } else {
      gtk_window_maximize(self->window);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_str_equal(method, "closeWindow")) {
    gtk_window_close(self->window);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(method_call, response, nullptr);
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  // A second launch (for example the browser handing back a link) shows the
  // window that is already there.
  if (self->window != nullptr) {
    show_window(self, nullptr, GDK_CURRENT_TIME);
    return;
  }

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->window = window;

  // The page reaches the top of the window and draws the window buttons
  // itself. A title bar widget that is never shown takes away both GTK's title
  // bar and the window manager's, and GTK still gives the window its resize
  // borders and, where the display can draw one, its shadow.
  gtk_window_set_titlebar(window, gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0));
  gtk_window_set_title(window, "Alisten");
  // The page is square to its corners; the theme's rounded ones would cut the
  // outline of the window short of them.
  g_autoptr(GtkCssProvider) square = gtk_css_provider_new();
  gtk_css_provider_load_from_data(square, "decoration { border-radius: 0; }",
                                  -1, nullptr);
  gtk_style_context_add_provider(
      gtk_widget_get_style_context(GTK_WIDGET(window)),
      GTK_STYLE_PROVIDER(square), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
  self->press_signal = g_signal_lookup("button-press-event", GTK_TYPE_WIDGET);
  self->press_hook = g_signal_add_emission_hook(
      self->press_signal, 0, button_press_hook, self, nullptr);

  load_window_state(self);
  const MonitorRoom room =
      monitor_room(gtk_widget_get_display(GTK_WIDGET(window)));
  gtk_window_set_default_size(window,
                              MIN(self->window_width, room.largest_width),
                              MIN(self->window_height, room.largest_height));
  if (self->window_maximized) {
    gtk_window_maximize(window);
  }
  g_signal_connect(window, "configure-event", G_CALLBACK(window_configure_cb),
                   self);
  g_signal_connect(window, "window-state-event", G_CALLBACK(window_state_cb),
                   self);
  g_signal_connect(window, "delete-event", G_CALLBACK(window_delete_cb), self);
  g_signal_connect(window, "destroy", G_CALLBACK(window_destroy_cb), self);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  apply_min_size(GTK_WIDGET(view));
  g_signal_connect_object(gtk_window_get_screen(window), "monitors-changed",
                          G_CALLBACK(monitors_changed_cb), view,
                          static_cast<GConnectFlags>(0));
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->window_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)), kWindowChannel,
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->window_channel, window_method_call_cb, self, nullptr);

  GDBusConnection* session_bus = g_application_get_dbus_connection(application);
  if (session_bus != nullptr) {
    g_autofree gchar* icon_path = tray_icon_path();
    self->tray =
        tray_icon_new(session_bus, icon_path, tray_open_cb, tray_quit_cb, self);
  }

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  // FALSE passes the command line on to the first instance, which is how a
  // link opened while the app runs reaches it.
  return FALSE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  if (self->save_timeout != 0) {
    g_source_remove(self->save_timeout);
    self->save_timeout = 0;
  }
  save_changed_window_state(self);
  g_clear_pointer(&self->tray, tray_icon_free);
  g_clear_object(&self->window_channel);
  if (self->press_hook != 0) {
    g_signal_remove_emission_hook(self->press_signal, self->press_hook);
    self->press_hook = 0;
  }
  g_clear_pointer(&self->last_press, gdk_event_free);

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  g_clear_pointer(&self->tray, tray_icon_free);
  g_clear_object(&self->window_channel);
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
                                     G_APPLICATION_HANDLES_COMMAND_LINE |
                                         G_APPLICATION_HANDLES_OPEN,
                                     nullptr));
}
