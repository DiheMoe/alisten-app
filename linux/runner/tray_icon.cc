#include "tray_icon.h"

#include <gdk-pixbuf/gdk-pixbuf.h>

struct _TrayIcon {
  GDBusConnection* connection;
  GDBusNodeInfo* node;
  GVariant* pixmaps;
  TrayIconOpen open;
  TrayIconQuit quit;
  gpointer user_data;
  gchar* activation_token;
  GCancellable* cancellable;
  guint item_registration;
  guint menu_registration;
  guint watcher_watch;
  guint watcher_subscription;
  gboolean registered;
  gboolean host_present;
};

static const gchar kWatcherName[] = "org.kde.StatusNotifierWatcher";
static const gchar kWatcherPath[] = "/StatusNotifierWatcher";
static const gchar kItemInterface[] = "org.kde.StatusNotifierItem";
static const gchar kMenuInterface[] = "com.canonical.dbusmenu";
static const gchar kItemPath[] = "/StatusNotifierItem";
static const gchar kMenuPath[] = "/StatusNotifierItem/Menu";
static const gchar kItemId[] = "moe.dihe.alisten";
static const gchar kTitle[] = "Alisten";
static const gchar kOpenLabel[] = "打开 Alisten";
static const gchar kQuitLabel[] = "退出";

static const gint kRootId = 0;
static const gint kOpenId = 1;
static const gint kSeparatorId = 2;
static const gint kQuitId = 3;
static const gint kMenuItems[] = {kOpenId, kSeparatorId, kQuitId};
static const guint kMenuRevision = 1;
static const gint kIconSizes[] = {32, 64};

static const gchar kIntrospection[] =
    "<node>"
    "<interface name='org.kde.StatusNotifierItem'>"
    "<property name='Category' type='s' access='read'/>"
    "<property name='Id' type='s' access='read'/>"
    "<property name='Title' type='s' access='read'/>"
    "<property name='Status' type='s' access='read'/>"
    "<property name='WindowId' type='i' access='read'/>"
    "<property name='IconThemePath' type='s' access='read'/>"
    "<property name='Menu' type='o' access='read'/>"
    "<property name='ItemIsMenu' type='b' access='read'/>"
    "<property name='IconName' type='s' access='read'/>"
    "<property name='IconPixmap' type='a(iiay)' access='read'/>"
    "<property name='OverlayIconName' type='s' access='read'/>"
    "<property name='OverlayIconPixmap' type='a(iiay)' access='read'/>"
    "<property name='AttentionIconName' type='s' access='read'/>"
    "<property name='AttentionIconPixmap' type='a(iiay)' access='read'/>"
    "<property name='AttentionMovieName' type='s' access='read'/>"
    "<property name='ToolTip' type='(sa(iiay)ss)' access='read'/>"
    "<method name='ContextMenu'>"
    "<arg name='x' type='i' direction='in'/>"
    "<arg name='y' type='i' direction='in'/>"
    "</method>"
    "<method name='Activate'>"
    "<arg name='x' type='i' direction='in'/>"
    "<arg name='y' type='i' direction='in'/>"
    "</method>"
    "<method name='ProvideXdgActivationToken'>"
    "<arg name='token' type='s' direction='in'/>"
    "</method>"
    "<method name='SecondaryActivate'>"
    "<arg name='x' type='i' direction='in'/>"
    "<arg name='y' type='i' direction='in'/>"
    "</method>"
    "<method name='Scroll'>"
    "<arg name='delta' type='i' direction='in'/>"
    "<arg name='orientation' type='s' direction='in'/>"
    "</method>"
    "<signal name='NewTitle'/>"
    "<signal name='NewIcon'/>"
    "<signal name='NewAttentionIcon'/>"
    "<signal name='NewOverlayIcon'/>"
    "<signal name='NewToolTip'/>"
    "<signal name='NewStatus'><arg name='status' type='s'/></signal>"
    "</interface>"
    "<interface name='com.canonical.dbusmenu'>"
    "<property name='Version' type='u' access='read'/>"
    "<property name='TextDirection' type='s' access='read'/>"
    "<property name='Status' type='s' access='read'/>"
    "<property name='IconThemePath' type='as' access='read'/>"
    "<method name='GetLayout'>"
    "<arg name='parentId' type='i' direction='in'/>"
    "<arg name='recursionDepth' type='i' direction='in'/>"
    "<arg name='propertyNames' type='as' direction='in'/>"
    "<arg name='revision' type='u' direction='out'/>"
    "<arg name='layout' type='(ia{sv}av)' direction='out'/>"
    "</method>"
    "<method name='GetGroupProperties'>"
    "<arg name='ids' type='ai' direction='in'/>"
    "<arg name='propertyNames' type='as' direction='in'/>"
    "<arg name='properties' type='a(ia{sv})' direction='out'/>"
    "</method>"
    "<method name='GetProperty'>"
    "<arg name='id' type='i' direction='in'/>"
    "<arg name='name' type='s' direction='in'/>"
    "<arg name='value' type='v' direction='out'/>"
    "</method>"
    "<method name='Event'>"
    "<arg name='id' type='i' direction='in'/>"
    "<arg name='eventId' type='s' direction='in'/>"
    "<arg name='data' type='v' direction='in'/>"
    "<arg name='timestamp' type='u' direction='in'/>"
    "</method>"
    "<method name='EventGroup'>"
    "<arg name='events' type='a(isvu)' direction='in'/>"
    "<arg name='idErrors' type='ai' direction='out'/>"
    "</method>"
    "<method name='AboutToShow'>"
    "<arg name='id' type='i' direction='in'/>"
    "<arg name='needUpdate' type='b' direction='out'/>"
    "</method>"
    "<method name='AboutToShowGroup'>"
    "<arg name='ids' type='ai' direction='in'/>"
    "<arg name='updatesNeeded' type='ai' direction='out'/>"
    "<arg name='idErrors' type='ai' direction='out'/>"
    "</method>"
    "<signal name='ItemsPropertiesUpdated'>"
    "<arg name='updatedProps' type='a(ia{sv})'/>"
    "<arg name='removedProps' type='a(ias)'/>"
    "</signal>"
    "<signal name='LayoutUpdated'>"
    "<arg name='revision' type='u'/>"
    "<arg name='parent' type='i'/>"
    "</signal>"
    "<signal name='ItemActivationRequested'>"
    "<arg name='id' type='i'/>"
    "<arg name='timestamp' type='u'/>"
    "</signal>"
    "</interface>"
    "</node>";

// The tray takes the pixels as ARGB in network byte order.
static GVariant* load_pixmaps(const gchar* icon_path) {
  GVariantBuilder pixmaps;
  g_variant_builder_init(&pixmaps, G_VARIANT_TYPE("a(iiay)"));
  for (const gint size : kIconSizes) {
    g_autoptr(GdkPixbuf) loaded =
        icon_path == nullptr
            ? nullptr
            : gdk_pixbuf_new_from_file_at_size(icon_path, size, size, nullptr);
    if (loaded == nullptr) {
      continue;
    }
    g_autoptr(GdkPixbuf) rgba = gdk_pixbuf_add_alpha(loaded, FALSE, 0, 0, 0);
    const gint width = gdk_pixbuf_get_width(rgba);
    const gint height = gdk_pixbuf_get_height(rgba);
    const gint stride = gdk_pixbuf_get_rowstride(rgba);
    const guchar* pixels = gdk_pixbuf_read_pixels(rgba);
    const gsize length = static_cast<gsize>(width) * height * 4;
    guchar* argb = static_cast<guchar*>(g_malloc(length));
    for (gint y = 0; y < height; y++) {
      const guchar* from = pixels + static_cast<gsize>(y) * stride;
      guchar* to = argb + static_cast<gsize>(y) * width * 4;
      for (gint x = 0; x < width; x++, from += 4, to += 4) {
        to[0] = from[3];
        to[1] = from[0];
        to[2] = from[1];
        to[3] = from[2];
      }
    }
    g_variant_builder_add(&pixmaps, "(ii@ay)", width, height,
                          g_variant_new_from_data(G_VARIANT_TYPE("ay"), argb,
                                                  length, TRUE, g_free, argb));
  }
  return g_variant_ref_sink(g_variant_builder_end(&pixmaps));
}

static gboolean is_menu_item(gint id) {
  return id >= kRootId && id <= kQuitId;
}

static gboolean wants(const gchar* const* names, const gchar* name) {
  return names == nullptr || names[0] == nullptr ||
         g_strv_contains(names, name);
}

static GVariant* menu_item_properties(gint id, const gchar* const* names) {
  GVariantBuilder properties;
  g_variant_builder_init(&properties, G_VARIANT_TYPE("a{sv}"));
  const gchar* name = nullptr;
  const gchar* value = nullptr;
  switch (id) {
    case kRootId:
      name = "children-display";
      value = "submenu";
      break;
    case kOpenId:
      name = "label";
      value = kOpenLabel;
      break;
    case kSeparatorId:
      name = "type";
      value = "separator";
      break;
    case kQuitId:
      name = "label";
      value = kQuitLabel;
      break;
  }
  if (name != nullptr && wants(names, name)) {
    g_variant_builder_add(&properties, "{sv}", name,
                          g_variant_new_string(value));
  }
  return g_variant_builder_end(&properties);
}

static GVariant* menu_layout(gint id, gint depth, const gchar* const* names) {
  GVariantBuilder children;
  g_variant_builder_init(&children, G_VARIANT_TYPE("av"));
  if (id == kRootId && depth != 0) {
    for (const gint child : kMenuItems) {
      g_variant_builder_add(&children, "v", menu_layout(child, 0, names));
    }
  }
  return g_variant_new("(i@a{sv}@av)", id, menu_item_properties(id, names),
                       g_variant_builder_end(&children));
}

static void open_window(TrayIcon* self, guint32 timestamp) {
  g_autofree gchar* token = g_steal_pointer(&self->activation_token);
  self->open(token, timestamp, self->user_data);
}

static void menu_event(TrayIcon* self,
                       gint id,
                       const gchar* event,
                       guint32 timestamp) {
  if (!g_str_equal(event, "clicked")) {
    return;
  }
  if (id == kOpenId) {
    open_window(self, timestamp);
  } else if (id == kQuitId) {
    self->quit(self->user_data);
  }
}

static void menu_method_call(GDBusConnection* connection,
                             const gchar* sender,
                             const gchar* object_path,
                             const gchar* interface_name,
                             const gchar* method_name,
                             GVariant* parameters,
                             GDBusMethodInvocation* invocation,
                             gpointer user_data) {
  TrayIcon* self = static_cast<TrayIcon*>(user_data);
  if (g_str_equal(method_name, "GetLayout")) {
    gint id = 0;
    gint depth = 0;
    g_autofree const gchar** names = nullptr;
    g_variant_get(parameters, "(ii^a&s)", &id, &depth, &names);
    if (!is_menu_item(id)) {
      g_dbus_method_invocation_return_error(invocation, G_DBUS_ERROR,
                                            G_DBUS_ERROR_INVALID_ARGS,
                                            "No menu item %d", id);
      return;
    }
    g_dbus_method_invocation_return_value(
        invocation, g_variant_new("(u@(ia{sv}av))", kMenuRevision,
                                  menu_layout(id, depth, names)));
  } else if (g_str_equal(method_name, "GetGroupProperties")) {
    g_autoptr(GVariant) ids = nullptr;
    g_autofree const gchar** names = nullptr;
    g_variant_get(parameters, "(@ai^a&s)", &ids, &names);
    GVariantBuilder items;
    g_variant_builder_init(&items, G_VARIANT_TYPE("a(ia{sv})"));
    gsize count = 0;
    const gint32* wanted = static_cast<const gint32*>(
        g_variant_get_fixed_array(ids, &count, sizeof(gint32)));
    for (gint id = kRootId; id <= kQuitId; id++) {
      gboolean listed = count == 0;
      for (gsize i = 0; i < count && !listed; i++) {
        listed = wanted[i] == id;
      }
      if (listed) {
        g_variant_builder_add(&items, "(i@a{sv})", id,
                              menu_item_properties(id, names));
      }
    }
    g_dbus_method_invocation_return_value(
        invocation,
        g_variant_new("(@a(ia{sv}))", g_variant_builder_end(&items)));
  } else if (g_str_equal(method_name, "GetProperty")) {
    gint id = 0;
    const gchar* name = nullptr;
    g_variant_get(parameters, "(i&s)", &id, &name);
    g_autoptr(GVariant) properties =
        g_variant_ref_sink(menu_item_properties(id, nullptr));
    g_autoptr(GVariant) value =
        g_variant_lookup_value(properties, name, nullptr);
    if (value == nullptr) {
      g_dbus_method_invocation_return_error(
          invocation, G_DBUS_ERROR, G_DBUS_ERROR_INVALID_ARGS,
          "No property %s on menu item %d", name, id);
      return;
    }
    g_dbus_method_invocation_return_value(invocation,
                                          g_variant_new("(v)", value));
  } else if (g_str_equal(method_name, "Event")) {
    gint id = 0;
    const gchar* event = nullptr;
    guint32 timestamp = 0;
    g_variant_get(parameters, "(i&s@vu)", &id, &event, nullptr, &timestamp);
    g_dbus_method_invocation_return_value(invocation, nullptr);
    menu_event(self, id, event, timestamp);
  } else if (g_str_equal(method_name, "EventGroup")) {
    g_autoptr(GVariant) events = g_variant_get_child_value(parameters, 0);
    g_dbus_method_invocation_return_value(invocation,
                                          g_variant_new("(ai)", nullptr));
    GVariantIter iter;
    g_variant_iter_init(&iter, events);
    gint id = 0;
    const gchar* event = nullptr;
    guint32 timestamp = 0;
    while (g_variant_iter_next(&iter, "(i&s@vu)", &id, &event, nullptr,
                               &timestamp)) {
      menu_event(self, id, event, timestamp);
    }
  } else if (g_str_equal(method_name, "AboutToShow")) {
    g_dbus_method_invocation_return_value(invocation,
                                          g_variant_new("(b)", FALSE));
  } else if (g_str_equal(method_name, "AboutToShowGroup")) {
    g_dbus_method_invocation_return_value(
        invocation, g_variant_new("(aiai)", nullptr, nullptr));
  }
}

static GVariant* menu_get_property(GDBusConnection* connection,
                                   const gchar* sender,
                                   const gchar* object_path,
                                   const gchar* interface_name,
                                   const gchar* property_name,
                                   GError** error,
                                   gpointer user_data) {
  if (g_str_equal(property_name, "Version")) {
    return g_variant_new_uint32(3);
  }
  if (g_str_equal(property_name, "TextDirection")) {
    return g_variant_new_string("ltr");
  }
  if (g_str_equal(property_name, "Status")) {
    return g_variant_new_string("normal");
  }
  return g_variant_new_strv(nullptr, 0);
}

static void item_method_call(GDBusConnection* connection,
                             const gchar* sender,
                             const gchar* object_path,
                             const gchar* interface_name,
                             const gchar* method_name,
                             GVariant* parameters,
                             GDBusMethodInvocation* invocation,
                             gpointer user_data) {
  TrayIcon* self = static_cast<TrayIcon*>(user_data);
  g_dbus_method_invocation_return_value(invocation, nullptr);
  if (g_str_equal(method_name, "ProvideXdgActivationToken")) {
    g_free(self->activation_token);
    g_variant_get(parameters, "(s)", &self->activation_token);
  } else if (g_str_equal(method_name, "Activate")) {
    open_window(self, 0);
  }
}

static GVariant* item_get_property(GDBusConnection* connection,
                                   const gchar* sender,
                                   const gchar* object_path,
                                   const gchar* interface_name,
                                   const gchar* property_name,
                                   GError** error,
                                   gpointer user_data) {
  TrayIcon* self = static_cast<TrayIcon*>(user_data);
  if (g_str_equal(property_name, "Category")) {
    return g_variant_new_string("ApplicationStatus");
  }
  if (g_str_equal(property_name, "Id")) {
    return g_variant_new_string(kItemId);
  }
  if (g_str_equal(property_name, "Title")) {
    return g_variant_new_string(kTitle);
  }
  if (g_str_equal(property_name, "Status")) {
    return g_variant_new_string("Active");
  }
  if (g_str_equal(property_name, "WindowId")) {
    return g_variant_new_int32(0);
  }
  if (g_str_equal(property_name, "Menu")) {
    return g_variant_new_object_path(kMenuPath);
  }
  if (g_str_equal(property_name, "ItemIsMenu")) {
    return g_variant_new_boolean(FALSE);
  }
  if (g_str_equal(property_name, "IconPixmap")) {
    return g_variant_ref(self->pixmaps);
  }
  if (g_str_has_suffix(property_name, "Pixmap")) {
    return g_variant_new("a(iiay)", nullptr);
  }
  if (g_str_equal(property_name, "ToolTip")) {
    return g_variant_new("(sa(iiay)ss)", "", nullptr, kTitle, "");
  }
  return g_variant_new_string("");
}

static const GDBusInterfaceVTable kMenuVTable = {menu_method_call,
                                                 menu_get_property, nullptr};
static const GDBusInterfaceVTable kItemVTable = {item_method_call,
                                                 item_get_property, nullptr};

// A call that was cancelled answers after the tray icon is gone, so
// |user_data| is only read once the call is known to have gone through.
static void register_cb(GObject* source,
                        GAsyncResult* result,
                        gpointer user_data) {
  g_autoptr(GVariant) reply =
      g_dbus_connection_call_finish(G_DBUS_CONNECTION(source), result, nullptr);
  if (reply != nullptr) {
    static_cast<TrayIcon*>(user_data)->registered = TRUE;
  }
}

static void host_cb(GObject* source, GAsyncResult* result, gpointer user_data) {
  g_autoptr(GVariant) reply =
      g_dbus_connection_call_finish(G_DBUS_CONNECTION(source), result, nullptr);
  if (reply == nullptr) {
    return;
  }
  g_autoptr(GVariant) value = nullptr;
  g_variant_get(reply, "(v)", &value);
  static_cast<TrayIcon*>(user_data)->host_present =
      g_variant_is_of_type(value, G_VARIANT_TYPE_BOOLEAN) &&
      g_variant_get_boolean(value);
}

static void query_host(TrayIcon* self) {
  g_dbus_connection_call(
      self->connection, kWatcherName, kWatcherPath,
      "org.freedesktop.DBus.Properties", "Get",
      g_variant_new("(ss)", kWatcherName, "IsStatusNotifierHostRegistered"),
      G_VARIANT_TYPE("(v)"), G_DBUS_CALL_FLAGS_NONE, -1, self->cancellable,
      host_cb, self);
}

static void watcher_appeared_cb(GDBusConnection* connection,
                                const gchar* name,
                                const gchar* name_owner,
                                gpointer user_data) {
  TrayIcon* self = static_cast<TrayIcon*>(user_data);
  // The item is named by its path alone: the watcher takes the sender of the
  // call as its owner, so no bus name has to be claimed.
  g_dbus_connection_call(
      self->connection, kWatcherName, kWatcherPath, kWatcherName,
      "RegisterStatusNotifierItem", g_variant_new("(s)", kItemPath), nullptr,
      G_DBUS_CALL_FLAGS_NONE, -1, self->cancellable, register_cb, self);
  query_host(self);
}

static void watcher_vanished_cb(GDBusConnection* connection,
                                const gchar* name,
                                gpointer user_data) {
  TrayIcon* self = static_cast<TrayIcon*>(user_data);
  self->registered = FALSE;
  self->host_present = FALSE;
}

static void watcher_signal_cb(GDBusConnection* connection,
                              const gchar* sender_name,
                              const gchar* object_path,
                              const gchar* interface_name,
                              const gchar* signal_name,
                              GVariant* parameters,
                              gpointer user_data) {
  if (g_str_has_prefix(signal_name, "StatusNotifierHost")) {
    query_host(static_cast<TrayIcon*>(user_data));
  }
}

TrayIcon* tray_icon_new(GDBusConnection* connection,
                        const gchar* icon_path,
                        TrayIconOpen open,
                        TrayIconQuit quit,
                        gpointer user_data) {
  TrayIcon* self = g_new0(TrayIcon, 1);
  self->connection = G_DBUS_CONNECTION(g_object_ref(connection));
  self->node = g_dbus_node_info_new_for_xml(kIntrospection, nullptr);
  self->pixmaps = load_pixmaps(icon_path);
  self->open = open;
  self->quit = quit;
  self->user_data = user_data;
  self->cancellable = g_cancellable_new();
  self->item_registration = g_dbus_connection_register_object(
      connection, kItemPath,
      g_dbus_node_info_lookup_interface(self->node, kItemInterface),
      &kItemVTable, self, nullptr, nullptr);
  self->menu_registration = g_dbus_connection_register_object(
      connection, kMenuPath,
      g_dbus_node_info_lookup_interface(self->node, kMenuInterface),
      &kMenuVTable, self, nullptr, nullptr);
  self->watcher_subscription = g_dbus_connection_signal_subscribe(
      connection, kWatcherName, kWatcherName, nullptr, kWatcherPath, nullptr,
      G_DBUS_SIGNAL_FLAGS_NONE, watcher_signal_cb, self, nullptr);
  self->watcher_watch = g_bus_watch_name_on_connection(
      connection, kWatcherName, G_BUS_NAME_WATCHER_FLAGS_NONE,
      watcher_appeared_cb, watcher_vanished_cb, self, nullptr);
  return self;
}

gboolean tray_icon_is_shown(TrayIcon* self) {
  return self != nullptr && self->registered && self->host_present;
}

void tray_icon_free(TrayIcon* self) {
  if (self == nullptr) {
    return;
  }
  g_cancellable_cancel(self->cancellable);
  g_bus_unwatch_name(self->watcher_watch);
  g_dbus_connection_signal_unsubscribe(self->connection,
                                       self->watcher_subscription);
  if (self->item_registration != 0) {
    g_dbus_connection_unregister_object(self->connection,
                                        self->item_registration);
  }
  if (self->menu_registration != 0) {
    g_dbus_connection_unregister_object(self->connection,
                                        self->menu_registration);
  }
  g_clear_object(&self->cancellable);
  g_clear_object(&self->connection);
  g_clear_pointer(&self->node, g_dbus_node_info_unref);
  g_clear_pointer(&self->pixmaps, g_variant_unref);
  g_free(self->activation_token);
  g_free(self);
}
