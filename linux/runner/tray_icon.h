#ifndef RUNNER_TRAY_ICON_H_
#define RUNNER_TRAY_ICON_H_

#include <gio/gio.h>

typedef struct _TrayIcon TrayIcon;

// |activation_token| is what the tray hands over on Wayland so that the window
// may take the focus, null when it gave none. |timestamp| is the time of the
// click, which X11 goes by instead, 0 when it is not known.
typedef void (*TrayIconOpen)(const gchar* activation_token,
                             guint32 timestamp,
                             gpointer user_data);
typedef void (*TrayIconQuit)(gpointer user_data);

// Puts the app in the session's tray as a StatusNotifierItem with a menu to
// open the window and to quit. A session without a tray, such as a stock
// GNOME, shows nothing: tray_icon_is_shown() tells the two apart.
TrayIcon* tray_icon_new(GDBusConnection* connection,
                        const gchar* icon_path,
                        TrayIconOpen open,
                        TrayIconQuit quit,
                        gpointer user_data);

gboolean tray_icon_is_shown(TrayIcon* tray);

void tray_icon_free(TrayIcon* tray);

#endif  // RUNNER_TRAY_ICON_H_
