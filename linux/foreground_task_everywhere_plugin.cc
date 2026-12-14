// Native side of foreground_task_everywhere on Linux (GTK 3).
//
// While the service runs it shows an AppIndicator / StatusNotifierItem in
// the panel. The library (libayatana-appindicator3 or libappindicator3) is
// loaded at run time, so apps still start where it is missing; they then
// run without an icon and closing the window is not turned into a hide
// (the user would have no way back to it). The menu shows the notification
// title and text, the notification buttons, "Open" and "Quit". Closing the
// window hides it, a GtkApplication inhibitor keeps the session from
// suspending (allowWakeLock), and launch at login writes an XDG autostart
// entry.
#include "include/foreground_task_everywhere/foreground_task_everywhere_plugin.h"

#include <dlfcn.h>
#include <flutter_linux/flutter_linux.h>
#include <glib/gstdio.h>
#include <gtk/gtk.h>

#include <cstring>
#include <string>
#include <vector>

#define FOREGROUND_TASK_EVERYWHERE_PLUGIN(obj)                                   \
  (G_TYPE_CHECK_INSTANCE_CAST((obj), foreground_task_everywhere_plugin_get_type(), \
                              ForegroundTaskEverywherePlugin))

namespace {

constexpr char kChannelName[] = "foreground_task_everywhere";
constexpr char kAutostartFlag[] = "--foreground-task-autostart";

// --- AppIndicator, loaded with dlopen -------------------------------------

typedef struct _AppIndicator AppIndicator;
typedef AppIndicator* (*AppIndicatorNewFn)(const gchar* id,
                                           const gchar* icon_name,
                                           int category);
typedef void (*AppIndicatorSetStatusFn)(AppIndicator* self, int status);
typedef void (*AppIndicatorSetMenuFn)(AppIndicator* self, GtkMenu* menu);
typedef void (*AppIndicatorSetTitleFn)(AppIndicator* self, const gchar* title);
typedef void (*AppIndicatorSetIconFullFn)(AppIndicator* self,
                                          const gchar* icon_name,
                                          const gchar* icon_desc);
typedef void (*AppIndicatorSetSecondaryTargetFn)(AppIndicator* self,
                                                 GtkWidget* menuitem);

constexpr int kCategoryApplicationStatus = 0;
constexpr int kStatusPassive = 0;
constexpr int kStatusActive = 1;

struct AppIndicatorApi {
  bool loaded = false;
  AppIndicatorNewFn create = nullptr;
  AppIndicatorSetStatusFn set_status = nullptr;
  AppIndicatorSetMenuFn set_menu = nullptr;
  AppIndicatorSetTitleFn set_title = nullptr;
  AppIndicatorSetIconFullFn set_icon_full = nullptr;
  AppIndicatorSetSecondaryTargetFn set_secondary_target = nullptr;
};

const AppIndicatorApi& IndicatorApi() {
  static AppIndicatorApi api = [] {
    AppIndicatorApi a;
    const char* names[] = {"libayatana-appindicator3.so.1",
                           "libappindicator3.so.1"};
    for (const char* name : names) {
      void* lib = dlopen(name, RTLD_LAZY | RTLD_LOCAL);
      if (lib == nullptr) continue;
      a.create = reinterpret_cast<AppIndicatorNewFn>(
          dlsym(lib, "app_indicator_new"));
      a.set_status = reinterpret_cast<AppIndicatorSetStatusFn>(
          dlsym(lib, "app_indicator_set_status"));
      a.set_menu = reinterpret_cast<AppIndicatorSetMenuFn>(
          dlsym(lib, "app_indicator_set_menu"));
      a.set_title = reinterpret_cast<AppIndicatorSetTitleFn>(
          dlsym(lib, "app_indicator_set_title"));
      a.set_icon_full = reinterpret_cast<AppIndicatorSetIconFullFn>(
          dlsym(lib, "app_indicator_set_icon_full"));
      a.set_secondary_target = reinterpret_cast<AppIndicatorSetSecondaryTargetFn>(
          dlsym(lib, "app_indicator_set_secondary_activate_target"));
      a.loaded = a.create != nullptr && a.set_status != nullptr &&
                 a.set_menu != nullptr;
      if (a.loaded) break;
      dlclose(lib);
    }
    return a;
  }();
  return api;
}

// --- libnotify, loaded with dlopen ----------------------------------------

typedef struct _NotifyNotification NotifyNotification;
typedef void (*NotifyActionCallback)(NotifyNotification* n, char* action,
                                     gpointer user_data);
typedef gboolean (*NotifyInitFn)(const char* app_name);
typedef NotifyNotification* (*NotifyNewFn)(const char* summary,
                                           const char* body,
                                           const char* icon);
typedef gboolean (*NotifyUpdateFn)(NotifyNotification* n, const char* summary,
                                   const char* body, const char* icon);
typedef void (*NotifyAddActionFn)(NotifyNotification* n, const char* action,
                                  const char* label,
                                  NotifyActionCallback callback,
                                  gpointer user_data, GFreeFunc free_func);
typedef void (*NotifyClearActionsFn)(NotifyNotification* n);
typedef gboolean (*NotifyShowFn)(NotifyNotification* n, GError** error);
typedef gboolean (*NotifyCloseFn)(NotifyNotification* n, GError** error);

struct NotifyApi {
  bool loaded = false;
  bool initted = false;
  NotifyInitFn init = nullptr;
  NotifyNewFn create = nullptr;
  NotifyUpdateFn update = nullptr;
  NotifyAddActionFn add_action = nullptr;
  NotifyClearActionsFn clear_actions = nullptr;
  NotifyShowFn show = nullptr;
  NotifyCloseFn close = nullptr;
};

NotifyApi& LibNotify() {
  static NotifyApi api = [] {
    NotifyApi a;
    void* lib = dlopen("libnotify.so.4", RTLD_LAZY | RTLD_LOCAL);
    if (lib == nullptr) return a;
    a.init = reinterpret_cast<NotifyInitFn>(dlsym(lib, "notify_init"));
    a.create = reinterpret_cast<NotifyNewFn>(dlsym(lib, "notify_notification_new"));
    a.update = reinterpret_cast<NotifyUpdateFn>(dlsym(lib, "notify_notification_update"));
    a.add_action = reinterpret_cast<NotifyAddActionFn>(
        dlsym(lib, "notify_notification_add_action"));
    a.clear_actions = reinterpret_cast<NotifyClearActionsFn>(
        dlsym(lib, "notify_notification_clear_actions"));
    a.show = reinterpret_cast<NotifyShowFn>(dlsym(lib, "notify_notification_show"));
    a.close = reinterpret_cast<NotifyCloseFn>(dlsym(lib, "notify_notification_close"));
    a.loaded = a.init && a.create && a.update && a.add_action && a.clear_actions &&
               a.show && a.close;
    if (!a.loaded) dlclose(lib);
    return a;
  }();
  return api;
}

// --- small helpers ---------------------------------------------------------

int64_t LookupInt(FlValue* map, const char* key, int64_t fallback) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) return fallback;
  FlValue* v = fl_value_lookup_string(map, key);
  if (v == nullptr || fl_value_get_type(v) != FL_VALUE_TYPE_INT) return fallback;
  return fl_value_get_int(v);
}

std::string LookupString(FlValue* map, const char* key, bool* found) {
  *found = false;
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) return "";
  FlValue* v = fl_value_lookup_string(map, key);
  if (v == nullptr || fl_value_get_type(v) != FL_VALUE_TYPE_STRING) return "";
  *found = true;
  return fl_value_get_string(v);
}

bool LookupBool(FlValue* map, const char* key, bool fallback) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) {
    return fallback;
  }
  FlValue* v = fl_value_lookup_string(map, key);
  if (v == nullptr || fl_value_get_type(v) != FL_VALUE_TYPE_BOOL) {
    return fallback;
  }
  return fl_value_get_bool(v);
}

std::string ExecutablePath() {
  g_autofree gchar* path = g_file_read_link("/proc/self/exe", nullptr);
  return path != nullptr ? path : "";
}

std::string ExecutableName() {
  std::string path = ExecutablePath();
  size_t slash = path.find_last_of('/');
  return slash == std::string::npos ? path : path.substr(slash + 1);
}

std::string AutostartFile() {
  return std::string(g_get_user_config_dir()) + "/autostart/" +
         ExecutableName() + "-foreground-task.desktop";
}

bool LaunchedAtLogin() {
  gchar* contents = nullptr;
  gsize length = 0;
  if (!g_file_get_contents("/proc/self/cmdline", &contents, &length, nullptr)) {
    return false;
  }
  bool found = false;
  // Arguments are separated by NUL bytes.
  for (gsize i = 0; i < length; i += strlen(contents + i) + 1) {
    if (strcmp(contents + i, kAutostartFlag) == 0) {
      found = true;
      break;
    }
  }
  g_free(contents);
  return found;
}

struct Button {
  std::string id;
  std::string text;
};

}  // namespace

struct _ForegroundTaskEverywherePlugin {
  GObject parent_instance;

  FlPluginRegistrar* registrar;
  FlMethodChannel* channel;
  gulong delete_handler;
  GtkWindow* delete_window;

  bool running;
  bool allow_close;
  AppIndicator* indicator;
  guint inhibit_cookie;

  std::string* title;
  std::string* text;
  std::vector<Button>* buttons;
  std::string* open_label;
  std::string* quit_label;
  std::string* icon_path;
  bool keep_awake;
  bool hide_on_close;
  bool show_open_item;
  bool show_quit_item;

  // Progress: 0 none, 1 progress_value of progress_max, 2 indeterminate.
  int progress_state;
  int64_t progress_value;
  int64_t progress_max;

  bool post_notification;
  int notification_count;
  std::string* last_notification_title;
  NotifyNotification* notification;
};

G_DEFINE_TYPE(ForegroundTaskEverywherePlugin, foreground_task_everywhere_plugin,
              g_object_get_type())

namespace {

GtkWindow* MainWindow(ForegroundTaskEverywherePlugin* self) {
  // The registrar's view is the most precise answer, but newer embedders
  // can return no view (or one not yet in a window).
  FlView* view = fl_plugin_registrar_get_view(self->registrar);
  if (view != nullptr) {
    GtkWidget* toplevel = gtk_widget_get_toplevel(GTK_WIDGET(view));
    if (GTK_IS_WINDOW(toplevel)) return GTK_WINDOW(toplevel);
  }
  // Otherwise: the first window of the app's GtkApplication.
  GApplication* app = g_application_get_default();
  if (app != nullptr && GTK_IS_APPLICATION(app)) {
    GList* windows = gtk_application_get_windows(GTK_APPLICATION(app));
    if (windows != nullptr) return GTK_WINDOW(windows->data);
  }
  return nullptr;
}

void Invoke(ForegroundTaskEverywherePlugin* self, const char* method,
            FlValue* args) {
  fl_method_channel_invoke_method(self->channel, method, args, nullptr,
                                  nullptr, nullptr);
}

void ShowMainWindow(ForegroundTaskEverywherePlugin* self) {
  GtkWindow* window = MainWindow(self);
  if (window == nullptr) return;
  gtk_widget_show(GTK_WIDGET(window));
  gtk_window_deiconify(window);
  gtk_window_present(window);
}

void HideMainWindow(ForegroundTaskEverywherePlugin* self) {
  GtkWindow* window = MainWindow(self);
  if (window != nullptr) gtk_widget_hide(GTK_WIDGET(window));
}

void OnMenuOpen(GtkMenuItem*, gpointer user_data) {
  auto* self = FOREGROUND_TASK_EVERYWHERE_PLUGIN(user_data);
  ShowMainWindow(self);
  Invoke(self, "onIndicatorPressed", nullptr);
}

void OnMenuQuit(GtkMenuItem*, gpointer user_data) {
  Invoke(FOREGROUND_TASK_EVERYWHERE_PLUGIN(user_data), "onQuitRequested", nullptr);
}

void OnMenuButton(GtkMenuItem* item, gpointer user_data) {
  auto* self = FOREGROUND_TASK_EVERYWHERE_PLUGIN(user_data);
  const char* id =
      static_cast<const char*>(g_object_get_data(G_OBJECT(item), "button-id"));
  if (id == nullptr) return;
  g_autoptr(FlValue) value = fl_value_new_string(id);
  Invoke(self, "onButtonPressed", value);
}

std::string TitleWithProgress(ForegroundTaskEverywherePlugin* self) {
  if (self->progress_state == 1 && self->progress_max > 0) {
    return *self->title + " (" +
           std::to_string(self->progress_value * 100 / self->progress_max) + "%)";
  }
  if (self->progress_state == 2) return *self->title + " (…)";
  return *self->title;
}

GtkMenu* BuildMenu(ForegroundTaskEverywherePlugin* self, GtkWidget** open_item) {
  GtkWidget* menu = gtk_menu_new();
  std::string first = TitleWithProgress(self);
  std::string header = self->text->empty() ? first : first + " — " + *self->text;
  GtkWidget* header_item = gtk_menu_item_new_with_label(header.c_str());
  gtk_widget_set_sensitive(header_item, FALSE);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), header_item);

  if (!self->buttons->empty()) {
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), gtk_separator_menu_item_new());
    for (const Button& b : *self->buttons) {
      GtkWidget* item = gtk_menu_item_new_with_label(b.text.c_str());
      g_object_set_data_full(G_OBJECT(item), "button-id", g_strdup(b.id.c_str()),
                             g_free);
      g_signal_connect(item, "activate", G_CALLBACK(OnMenuButton), self);
      gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);
    }
  }

  *open_item = nullptr;
  if (self->show_open_item || self->show_quit_item) {
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), gtk_separator_menu_item_new());
    if (self->show_open_item) {
      GtkWidget* item = gtk_menu_item_new_with_label(self->open_label->c_str());
      g_signal_connect(item, "activate", G_CALLBACK(OnMenuOpen), self);
      gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);
      *open_item = item;
    }
    if (self->show_quit_item) {
      GtkWidget* item = gtk_menu_item_new_with_label(self->quit_label->c_str());
      g_signal_connect(item, "activate", G_CALLBACK(OnMenuQuit), self);
      gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);
    }
  }
  gtk_widget_show_all(menu);
  return GTK_MENU(menu);
}

std::string IconName(ForegroundTaskEverywherePlugin* self) {
  if (!self->icon_path->empty()) return *self->icon_path;
  GtkWindow* window = MainWindow(self);
  const gchar* name = window != nullptr ? gtk_window_get_icon_name(window) : nullptr;
  if (name != nullptr && *name != '\0') return name;
  return "application-x-executable";
}

void UpdateIndicator(ForegroundTaskEverywherePlugin* self) {
  const AppIndicatorApi& api = IndicatorApi();
  if (!api.loaded) return;
  std::string icon = IconName(self);
  if (self->indicator == nullptr) {
    std::string id = ExecutableName() + "-foreground-task";
    self->indicator =
        api.create(id.c_str(), icon.c_str(), kCategoryApplicationStatus);
  } else if (api.set_icon_full != nullptr) {
    api.set_icon_full(self->indicator, icon.c_str(), self->title->c_str());
  }
  if (self->indicator == nullptr) return;
  if (api.set_title != nullptr) {
    std::string title = TitleWithProgress(self);
    api.set_title(self->indicator, title.c_str());
  }
  GtkWidget* open_item = nullptr;
  GtkMenu* menu = BuildMenu(self, &open_item);
  api.set_menu(self->indicator, menu);
  // Middle click on the icon opens the window.
  if (api.set_secondary_target != nullptr && open_item != nullptr) {
    api.set_secondary_target(self->indicator, open_item);
  }
  api.set_status(self->indicator, kStatusActive);
}

void OnNotificationAction(NotifyNotification*, char* action, gpointer user_data) {
  auto* self = FOREGROUND_TASK_EVERYWHERE_PLUGIN(user_data);
  if (action == nullptr) return;
  if (strcmp(action, "default") == 0) {
    ShowMainWindow(self);
    Invoke(self, "onIndicatorPressed", nullptr);
    return;
  }
  for (const Button& b : *self->buttons) {
    if (b.id == action) {
      g_autoptr(FlValue) value = fl_value_new_string(action);
      Invoke(self, "onButtonPressed", value);
      return;
    }
  }
}

// A desktop notification through libnotify (loaded at run time), with the
// notification buttons as actions and a click on it as "default".
void ShowSystemNotification(ForegroundTaskEverywherePlugin* self) {
  self->notification_count++;
  *self->last_notification_title = *self->title;
  NotifyApi& api = LibNotify();
  if (!api.loaded) return;
  if (!api.initted) {
    std::string name = ExecutableName();
    api.initted = api.init(name.c_str());
    if (!api.initted) return;
  }
  std::string icon = IconName(self);
  if (self->notification == nullptr) {
    self->notification =
        api.create(self->title->c_str(), self->text->c_str(), icon.c_str());
    if (self->notification == nullptr) return;
  } else {
    api.update(self->notification, self->title->c_str(), self->text->c_str(),
               icon.c_str());
  }
  api.clear_actions(self->notification);
  api.add_action(self->notification, "default", "Open", OnNotificationAction,
                 self, nullptr);
  for (const Button& b : *self->buttons) {
    api.add_action(self->notification, b.id.c_str(), b.text.c_str(),
                   OnNotificationAction, self, nullptr);
  }
  api.show(self->notification, nullptr);
}

void RemoveSystemNotification(ForegroundTaskEverywherePlugin* self) {
  if (self->notification == nullptr) return;
  LibNotify().close(self->notification, nullptr);
  g_object_unref(self->notification);
  self->notification = nullptr;
}

void RemoveIndicator(ForegroundTaskEverywherePlugin* self) {
  if (self->indicator == nullptr) return;
  IndicatorApi().set_status(self->indicator, kStatusPassive);
  g_object_unref(self->indicator);
  self->indicator = nullptr;
}

void SetKeepAwake(ForegroundTaskEverywherePlugin* self, bool on) {
  GtkWindow* window = MainWindow(self);
  GtkApplication* app = window != nullptr ? gtk_window_get_application(window)
                                          : nullptr;
  if (app == nullptr) return;
  if (on && self->inhibit_cookie == 0) {
    self->inhibit_cookie = gtk_application_inhibit(
        app, window, GTK_APPLICATION_INHIBIT_SUSPEND,
        "Foreground task is running");
  } else if (!on && self->inhibit_cookie != 0) {
    gtk_application_uninhibit(app, self->inhibit_cookie);
    self->inhibit_cookie = 0;
  }
}

void SetLaunchAtLogin(bool on) {
  std::string file = AutostartFile();
  if (on) {
    std::string dir = std::string(g_get_user_config_dir()) + "/autostart";
    g_mkdir_with_parents(dir.c_str(), 0700);
    g_autofree gchar* quoted = g_shell_quote(ExecutablePath().c_str());
    std::string entry = std::string("[Desktop Entry]\n") +
                        "Type=Application\n" +
                        "Name=" + ExecutableName() + "\n" +
                        "Exec=" + quoted + " " + kAutostartFlag + "\n" +
                        "X-GNOME-Autostart-enabled=true\n" +
                        "NoDisplay=true\n";
    g_file_set_contents(file.c_str(), entry.c_str(), -1, nullptr);
  } else {
    // Remove only an entry this plugin wrote (it carries our flag).
    gchar* contents = nullptr;
    if (g_file_get_contents(file.c_str(), &contents, nullptr, nullptr)) {
      if (strstr(contents, kAutostartFlag) != nullptr) g_unlink(file.c_str());
      g_free(contents);
    }
  }
}

gboolean OnDeleteEvent(GtkWidget*, GdkEvent*, gpointer user_data) {
  auto* self = FOREGROUND_TASK_EVERYWHERE_PLUGIN(user_data);
  // Hide only when there is an icon to bring the window back.
  if (self->running && self->hide_on_close && !self->allow_close &&
      self->indicator != nullptr) {
    HideMainWindow(self);
    return TRUE;
  }
  return FALSE;
}

void ConnectDeleteHandler(ForegroundTaskEverywherePlugin* self) {
  if (self->delete_handler != 0) return;
  GtkWindow* window = MainWindow(self);
  if (window == nullptr) return;
  self->delete_window = window;
  g_object_add_weak_pointer(G_OBJECT(window),
                            reinterpret_cast<gpointer*>(&self->delete_window));
  self->delete_handler = g_signal_connect(window, "delete-event",
                                          G_CALLBACK(OnDeleteEvent), self);
}

void ApplyArgs(ForegroundTaskEverywherePlugin* self, FlValue* args) {
  bool found = false;
  std::string v = LookupString(args, "title", &found);
  if (found) *self->title = v;
  v = LookupString(args, "text", &found);
  if (found) *self->text = v;
  self->keep_awake = LookupBool(args, "keepAwake", self->keep_awake);
  self->post_notification = LookupBool(args, "postNotification", false);

  self->progress_state = 0;
  FlValue* progress = fl_value_lookup_string(args, "progress");
  if (progress != nullptr && fl_value_get_type(progress) == FL_VALUE_TYPE_MAP) {
    if (LookupBool(progress, "indeterminate", false)) {
      self->progress_state = 2;
    } else {
      self->progress_max = LookupInt(progress, "max", 0);
      self->progress_value = LookupInt(progress, "progress", 0);
      if (self->progress_max > 0) self->progress_state = 1;
    }
  }

  FlValue* list = fl_value_lookup_string(args, "buttons");
  if (list != nullptr && fl_value_get_type(list) == FL_VALUE_TYPE_LIST) {
    self->buttons->clear();
    for (size_t i = 0; i < fl_value_get_length(list); ++i) {
      FlValue* item = fl_value_get_list_value(list, i);
      Button b;
      b.id = LookupString(item, "id", &found);
      b.text = LookupString(item, "text", &found);
      if (!found) b.text = b.id;
      if (!b.id.empty()) self->buttons->push_back(b);
    }
  }

  FlValue* d = fl_value_lookup_string(args, "desktop");
  if (d != nullptr && fl_value_get_type(d) == FL_VALUE_TYPE_MAP) {
    self->hide_on_close = LookupBool(d, "hideWindowOnClose", self->hide_on_close);
    self->show_open_item = LookupBool(d, "showOpenMenuItem", self->show_open_item);
    self->show_quit_item = LookupBool(d, "showQuitMenuItem", self->show_quit_item);
    v = LookupString(d, "openMenuLabel", &found);
    if (found) *self->open_label = v;
    v = LookupString(d, "quitMenuLabel", &found);
    if (found) *self->quit_label = v;
    v = LookupString(d, "linuxTrayIconPath", &found);
    *self->icon_path = found ? v : "";
  }
}

void Stop(ForegroundTaskEverywherePlugin* self) {
  bool was_running = self->running;
  self->running = false;
  self->progress_state = 0;
  RemoveIndicator(self);
  RemoveSystemNotification(self);
  SetKeepAwake(self, false);
  SetLaunchAtLogin(false);
  // Without the icon a hidden window could not be reached any more.
  GtkWindow* window = MainWindow(self);
  if (was_running && !self->allow_close && window != nullptr &&
      !gtk_widget_get_visible(GTK_WIDGET(window))) {
    ShowMainWindow(self);
  }
}

void HandleMethodCall(ForegroundTaskEverywherePlugin* self,
                      FlMethodCall* method_call) {
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  bool is_map = args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP;
  g_autoptr(FlMethodResponse) response = nullptr;

  if (strcmp(method, "startIndicator") == 0 ||
      strcmp(method, "updateIndicator") == 0) {
    if (is_map) ApplyArgs(self, args);
    bool start = strcmp(method, "startIndicator") == 0;
    if (start) {
      self->running = true;
      self->allow_close = false;
      ConnectDeleteHandler(self);
    }
    if (self->running) {
      UpdateIndicator(self);
      if (self->post_notification) ShowSystemNotification(self);
      SetKeepAwake(self, self->keep_awake);
      if (is_map) {
        FlValue* login = fl_value_lookup_string(args, "launchAtLogin");
        if (login != nullptr && fl_value_get_type(login) == FL_VALUE_TYPE_BOOL) {
          SetLaunchAtLogin(fl_value_get_bool(login));
        }
      }
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (strcmp(method, "stopIndicator") == 0) {
    Stop(self);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (strcmp(method, "showWindow") == 0) {
    ShowMainWindow(self);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (strcmp(method, "hideWindow") == 0) {
    HideMainWindow(self);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (strcmp(method, "isWindowVisible") == 0) {
    GtkWindow* window = MainWindow(self);
    bool visible = window != nullptr && gtk_widget_get_visible(GTK_WIDGET(window));
    g_autoptr(FlValue) result = fl_value_new_bool(visible);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (strcmp(method, "quitApp") == 0) {
    self->allow_close = true;
    Stop(self);
    GtkWindow* window = MainWindow(self);
    if (window != nullptr) gtk_window_close(window);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (strcmp(method, "debugState") == 0) {
    int64_t progress = -1;
    if (self->progress_state == 2) progress = -2;
    if (self->progress_state == 1 && self->progress_max > 0) {
      progress = self->progress_value * 100 / self->progress_max;
    }
    std::string first = TitleWithProgress(self);
    std::string tooltip = self->text->empty() ? first : first + "\n" + *self->text;
    g_autoptr(FlValue) result = fl_value_new_map();
    fl_value_set_string_take(result, "notifications",
                             fl_value_new_int(self->notification_count));
    fl_value_set_string_take(result, "lastNotificationTitle",
                             fl_value_new_string(self->last_notification_title->c_str()));
    fl_value_set_string_take(result, "progress", fl_value_new_int(progress));
    fl_value_set_string_take(result, "tooltip", fl_value_new_string(tooltip.c_str()));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (strcmp(method, "wasLaunchedAtLogin") == 0) {
    g_autoptr(FlValue) result = fl_value_new_bool(LaunchedAtLogin());
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(method_call, response, nullptr);
}

}  // namespace

static void foreground_task_everywhere_plugin_dispose(GObject* object) {
  auto* self = FOREGROUND_TASK_EVERYWHERE_PLUGIN(object);
  if (self->delete_handler != 0 && self->delete_window != nullptr) {
    g_signal_handler_disconnect(self->delete_window, self->delete_handler);
    g_object_remove_weak_pointer(
        G_OBJECT(self->delete_window),
        reinterpret_cast<gpointer*>(&self->delete_window));
  }
  self->delete_handler = 0;
  RemoveIndicator(self);
  RemoveSystemNotification(self);
  g_clear_object(&self->channel);
  G_OBJECT_CLASS(foreground_task_everywhere_plugin_parent_class)->dispose(object);
}

static void foreground_task_everywhere_plugin_finalize(GObject* object) {
  auto* self = FOREGROUND_TASK_EVERYWHERE_PLUGIN(object);
  delete self->title;
  delete self->text;
  delete self->buttons;
  delete self->open_label;
  delete self->quit_label;
  delete self->icon_path;
  delete self->last_notification_title;
  G_OBJECT_CLASS(foreground_task_everywhere_plugin_parent_class)->finalize(object);
}

static void foreground_task_everywhere_plugin_class_init(
    ForegroundTaskEverywherePluginClass* klass) {
  G_OBJECT_CLASS(klass)->dispose = foreground_task_everywhere_plugin_dispose;
  G_OBJECT_CLASS(klass)->finalize = foreground_task_everywhere_plugin_finalize;
}

static void foreground_task_everywhere_plugin_init(ForegroundTaskEverywherePlugin* self) {
  self->registrar = nullptr;
  self->channel = nullptr;
  self->delete_handler = 0;
  self->delete_window = nullptr;
  self->running = false;
  self->allow_close = false;
  self->indicator = nullptr;
  self->inhibit_cookie = 0;
  self->title = new std::string();
  self->text = new std::string();
  self->buttons = new std::vector<Button>();
  self->open_label = new std::string("Open");
  self->quit_label = new std::string("Quit");
  self->icon_path = new std::string();
  self->keep_awake = false;
  self->hide_on_close = true;
  self->show_open_item = true;
  self->show_quit_item = true;
  self->progress_state = 0;
  self->progress_value = 0;
  self->progress_max = 0;
  self->post_notification = false;
  self->notification_count = 0;
  self->last_notification_title = new std::string();
  self->notification = nullptr;
}

static void method_call_cb(FlMethodChannel*, FlMethodCall* method_call,
                           gpointer user_data) {
  HandleMethodCall(FOREGROUND_TASK_EVERYWHERE_PLUGIN(user_data), method_call);
}

void foreground_task_everywhere_plugin_register_with_registrar(
    FlPluginRegistrar* registrar) {
  ForegroundTaskEverywherePlugin* plugin = FOREGROUND_TASK_EVERYWHERE_PLUGIN(
      g_object_new(foreground_task_everywhere_plugin_get_type(), nullptr));
  plugin->registrar = registrar;

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  plugin->channel =
      fl_method_channel_new(fl_plugin_registrar_get_messenger(registrar),
                            kChannelName, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(plugin->channel, method_call_cb,
                                            g_object_ref(plugin),
                                            g_object_unref);

  g_object_unref(plugin);
}
