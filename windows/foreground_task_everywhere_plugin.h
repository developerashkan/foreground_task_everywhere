#ifndef FLUTTER_PLUGIN_FOREGROUND_TASK_EVERYWHERE_PLUGIN_H_
#define FLUTTER_PLUGIN_FOREGROUND_TASK_EVERYWHERE_PLUGIN_H_

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <windows.h>
#include <shellapi.h>
#include <shobjidl.h>

#include <memory>
#include <optional>
#include <string>
#include <vector>

namespace foreground_task_everywhere {

// Native side of foreground_task_everywhere on Windows.
//
// While the service runs it shows a notification-area (tray) icon whose
// tooltip is the notification title and text and whose menu holds the
// notification buttons plus "Open" and "Quit". Closing the window hides it
// instead of quitting. It also keeps the system awake, opts the process out
// of Efficiency mode and registers launch at login, as asked from Dart.
class ForegroundTaskEverywherePlugin : public flutter::Plugin {
 public:
  static void RegisterWithRegistrar(flutter::PluginRegistrarWindows* registrar);

  ForegroundTaskEverywherePlugin(
      flutter::PluginRegistrarWindows* registrar,
      std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel);

  virtual ~ForegroundTaskEverywherePlugin();

  ForegroundTaskEverywherePlugin(const ForegroundTaskEverywherePlugin&) = delete;
  ForegroundTaskEverywherePlugin& operator=(const ForegroundTaskEverywherePlugin&) =
      delete;

 private:
  struct Button {
    std::wstring id;
    std::wstring text;
  };

  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  std::optional<LRESULT> HandleWindowProc(HWND hwnd, UINT message,
                                          WPARAM wparam, LPARAM lparam);

  void ApplyArgs(const flutter::EncodableMap& args);
  void ShowTrayIcon();
  void UpdateTrayIcon();
  void RemoveTrayIcon();
  void ShowTrayMenu();
  void ShowSystemNotification();
  void ApplyTaskbarProgress();
  std::wstring TrayTip() const;
  void LoadTrayIcon(const std::wstring& path);
  void SetKeepAwake(bool on);
  void SetEfficiencyModeAllowed(bool allowed);
  void SetLaunchAtLogin(bool on);
  void ShowMainWindow();
  void HideMainWindow();
  void Stop();
  HWND MainWindow() const;
  void Invoke(const std::string& method,
              std::unique_ptr<flutter::EncodableValue> args = nullptr);

  flutter::PluginRegistrarWindows* registrar_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  int window_proc_id_ = -1;
  UINT taskbar_created_message_ = 0;

  bool running_ = false;
  bool tray_added_ = false;
  bool allow_close_ = false;
  HICON icon_ = nullptr;
  bool owns_icon_ = false;
  std::wstring icon_path_;

  std::wstring title_;
  std::wstring text_;
  std::vector<Button> buttons_;
  bool hide_on_close_ = true;
  bool show_open_item_ = true;
  std::wstring open_label_ = L"Open";
  bool show_quit_item_ = true;
  std::wstring quit_label_ = L"Quit";
  bool keep_awake_ = false;
  bool efficiency_opt_out_ = false;
  bool launch_at_login_registered_ = false;

  // Progress: 0 none, 1 a bar at progress_value_ of progress_max_,
  // 2 indeterminate.
  int progress_state_ = 0;
  int64_t progress_value_ = 0;
  int64_t progress_max_ = 0;
  ITaskbarList3* taskbar_ = nullptr;

  bool post_notification_ = false;
  int notification_count_ = 0;
  std::wstring last_notification_title_;
};

}  // namespace foreground_task_everywhere

#endif  // FLUTTER_PLUGIN_FOREGROUND_TASK_EVERYWHERE_PLUGIN_H_
