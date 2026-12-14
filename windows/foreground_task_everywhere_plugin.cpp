#include "foreground_task_everywhere_plugin.h"

#include <flutter/standard_method_codec.h>
#include <windows.h>
#include <processthreadsapi.h>
#include <shellapi.h>

#include <memory>
#include <string>

namespace foreground_task_everywhere {

namespace {

constexpr UINT kTrayMessage = WM_APP + 0x3E1;
constexpr UINT kTrayIconId = 1;
constexpr UINT kMenuOpen = 1;
constexpr UINT kMenuQuit = 2;
constexpr UINT kMenuFirstButton = 100;
constexpr wchar_t kRunKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr wchar_t kAutostartFlag[] = L"--foreground-task-autostart";

std::wstring Utf16(const std::string& s) {
  if (s.empty()) return std::wstring();
  int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                              nullptr, 0);
  std::wstring out(n, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                      out.data(), n);
  return out;
}

std::string Utf8(const std::wstring& s) {
  if (s.empty()) return std::string();
  int n = WideCharToMultiByte(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                              nullptr, 0, nullptr, nullptr);
  std::string out(n, '\0');
  WideCharToMultiByte(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                      out.data(), n, nullptr, nullptr);
  return out;
}

const flutter::EncodableValue* Find(const flutter::EncodableMap& map,
                                    const char* key) {
  auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end() || it->second.IsNull()) return nullptr;
  return &it->second;
}

std::optional<std::wstring> GetString(const flutter::EncodableMap& map,
                                      const char* key) {
  const flutter::EncodableValue* v = Find(map, key);
  if (v == nullptr) return std::nullopt;
  if (auto s = std::get_if<std::string>(v)) return Utf16(*s);
  return std::nullopt;
}

std::optional<bool> GetBool(const flutter::EncodableMap& map, const char* key) {
  const flutter::EncodableValue* v = Find(map, key);
  if (v == nullptr) return std::nullopt;
  if (auto b = std::get_if<bool>(v)) return *b;
  return std::nullopt;
}

std::optional<int64_t> GetInt(const flutter::EncodableMap& map, const char* key) {
  const flutter::EncodableValue* v = Find(map, key);
  if (v == nullptr) return std::nullopt;
  if (auto i = std::get_if<int32_t>(v)) return *i;
  if (auto l = std::get_if<int64_t>(v)) return *l;
  return std::nullopt;
}

std::wstring ExecutablePath() {
  std::wstring path(MAX_PATH, L'\0');
  for (;;) {
    DWORD n = GetModuleFileNameW(nullptr, path.data(),
                                 static_cast<DWORD>(path.size()));
    if (n < path.size()) {
      path.resize(n);
      return path;
    }
    path.resize(path.size() * 2);
  }
}

// The Run value name: the executable name without ".exe".
std::wstring RunValueName() {
  std::wstring path = ExecutablePath();
  size_t slash = path.find_last_of(L"\\/");
  std::wstring name = slash == std::wstring::npos ? path : path.substr(slash + 1);
  size_t dot = name.find_last_of(L'.');
  if (dot != std::wstring::npos) name.resize(dot);
  return name;
}

}  // namespace

// static
void ForegroundTaskEverywherePlugin::RegisterWithRegistrar(
    flutter::PluginRegistrarWindows* registrar) {
  auto channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          registrar->messenger(), "foreground_task_everywhere",
          &flutter::StandardMethodCodec::GetInstance());
  auto plugin = std::make_unique<ForegroundTaskEverywherePlugin>(
      registrar, std::move(channel));
  registrar->AddPlugin(std::move(plugin));
}

ForegroundTaskEverywherePlugin::ForegroundTaskEverywherePlugin(
    flutter::PluginRegistrarWindows* registrar,
    std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel)
    : registrar_(registrar), channel_(std::move(channel)) {
  taskbar_created_message_ = RegisterWindowMessageW(L"TaskbarCreated");
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    HandleMethodCall(call, std::move(result));
  });
  window_proc_id_ = registrar_->RegisterTopLevelWindowProcDelegate(
      [this](HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
        return HandleWindowProc(hwnd, message, wparam, lparam);
      });
}

ForegroundTaskEverywherePlugin::~ForegroundTaskEverywherePlugin() {
  registrar_->UnregisterTopLevelWindowProcDelegate(window_proc_id_);
  channel_->SetMethodCallHandler(nullptr);
  RemoveTrayIcon();
  SetKeepAwake(false);
  if (taskbar_ != nullptr) taskbar_->Release();
  if (owns_icon_ && icon_ != nullptr) DestroyIcon(icon_);
}

HWND ForegroundTaskEverywherePlugin::MainWindow() const {
  flutter::FlutterView* view = registrar_->GetView();
  if (view == nullptr) return nullptr;
  HWND child = view->GetNativeWindow();
  return child == nullptr ? nullptr : GetAncestor(child, GA_ROOT);
}

void ForegroundTaskEverywherePlugin::Invoke(
    const std::string& method, std::unique_ptr<flutter::EncodableValue> args) {
  channel_->InvokeMethod(method, std::move(args));
}

void ForegroundTaskEverywherePlugin::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());

  if (method == "startIndicator" || method == "updateIndicator") {
    if (args != nullptr) ApplyArgs(*args);
    if (method == "startIndicator") {
      running_ = true;
      allow_close_ = false;
      ShowTrayIcon();
    } else if (running_) {
      UpdateTrayIcon();
    }
    if (running_) {
      ApplyTaskbarProgress();
      if (post_notification_) ShowSystemNotification();
    }
    if (running_ && args != nullptr) {
      SetKeepAwake(keep_awake_);
      SetEfficiencyModeAllowed(!efficiency_opt_out_);
      if (auto login = GetBool(*args, "launchAtLogin")) SetLaunchAtLogin(*login);
    }
    result->Success();
  } else if (method == "stopIndicator") {
    Stop();
    result->Success();
  } else if (method == "showWindow") {
    ShowMainWindow();
    result->Success();
  } else if (method == "hideWindow") {
    HideMainWindow();
    result->Success();
  } else if (method == "isWindowVisible") {
    HWND hwnd = MainWindow();
    bool visible = hwnd != nullptr && IsWindowVisible(hwnd) && !IsIconic(hwnd);
    result->Success(flutter::EncodableValue(visible));
  } else if (method == "quitApp") {
    allow_close_ = true;
    Stop();
    HWND hwnd = MainWindow();
    if (hwnd != nullptr) PostMessageW(hwnd, WM_CLOSE, 0, 0);
    result->Success();
  } else if (method == "debugState") {
    int64_t progress = -1;
    if (progress_state_ == 2) progress = -2;
    if (progress_state_ == 1 && progress_max_ > 0) {
      progress = progress_value_ * 100 / progress_max_;
    }
    flutter::EncodableMap state;
    state[flutter::EncodableValue("notifications")] =
        flutter::EncodableValue(notification_count_);
    state[flutter::EncodableValue("lastNotificationTitle")] =
        flutter::EncodableValue(Utf8(last_notification_title_));
    state[flutter::EncodableValue("progress")] = flutter::EncodableValue(progress);
    state[flutter::EncodableValue("tooltip")] = flutter::EncodableValue(Utf8(TrayTip()));
    result->Success(flutter::EncodableValue(state));
  } else if (method == "wasLaunchedAtLogin") {
    std::wstring command_line = GetCommandLineW();
    result->Success(flutter::EncodableValue(
        command_line.find(kAutostartFlag) != std::wstring::npos));
  } else {
    result->NotImplemented();
  }
}

void ForegroundTaskEverywherePlugin::ApplyArgs(const flutter::EncodableMap& args) {
  if (auto v = GetString(args, "title")) title_ = *v;
  if (auto v = GetString(args, "text")) text_ = *v;
  if (auto v = GetBool(args, "keepAwake")) keep_awake_ = *v;
  post_notification_ = GetBool(args, "postNotification").value_or(false);

  progress_state_ = 0;
  if (const auto* progress_value = Find(args, "progress")) {
    if (const auto* p = std::get_if<flutter::EncodableMap>(progress_value)) {
      if (GetBool(*p, "indeterminate").value_or(false)) {
        progress_state_ = 2;
      } else {
        progress_max_ = GetInt(*p, "max").value_or(0);
        progress_value_ = GetInt(*p, "progress").value_or(0);
        if (progress_max_ > 0) progress_state_ = 1;
      }
    }
  }

  if (const auto* list_value = Find(args, "buttons")) {
    if (const auto* list = std::get_if<flutter::EncodableList>(list_value)) {
      buttons_.clear();
      for (const auto& item : *list) {
        const auto* map = std::get_if<flutter::EncodableMap>(&item);
        if (map == nullptr) continue;
        Button b;
        b.id = GetString(*map, "id").value_or(L"");
        b.text = GetString(*map, "text").value_or(b.id);
        if (!b.id.empty()) buttons_.push_back(b);
      }
    }
  }

  if (const auto* desktop_value = Find(args, "desktop")) {
    if (const auto* d = std::get_if<flutter::EncodableMap>(desktop_value)) {
      if (auto v = GetBool(*d, "hideWindowOnClose")) hide_on_close_ = *v;
      if (auto v = GetBool(*d, "showOpenMenuItem")) show_open_item_ = *v;
      if (auto v = GetString(*d, "openMenuLabel")) open_label_ = *v;
      if (auto v = GetBool(*d, "showQuitMenuItem")) show_quit_item_ = *v;
      if (auto v = GetString(*d, "quitMenuLabel")) quit_label_ = *v;
      if (auto v = GetBool(*d, "windowsDisableEfficiencyMode")) {
        efficiency_opt_out_ = *v;
      }
      std::wstring path = GetString(*d, "windowsTrayIconPath").value_or(L"");
      if (icon_ == nullptr || path != icon_path_) LoadTrayIcon(path);
    }
  }
  if (icon_ == nullptr) LoadTrayIcon(L"");
}

void ForegroundTaskEverywherePlugin::LoadTrayIcon(const std::wstring& path) {
  if (owns_icon_ && icon_ != nullptr) DestroyIcon(icon_);
  icon_ = nullptr;
  owns_icon_ = false;
  icon_path_ = path;
  int cx = GetSystemMetrics(SM_CXSMICON);
  int cy = GetSystemMetrics(SM_CYSMICON);
  if (!path.empty()) {
    icon_ = static_cast<HICON>(
        LoadImageW(nullptr, path.c_str(), IMAGE_ICON, cx, cy, LR_LOADFROMFILE));
    owns_icon_ = icon_ != nullptr;
  }
  if (icon_ == nullptr) {
    HICON small_icon = nullptr;
    std::wstring exe = ExecutablePath();
    if (ExtractIconExW(exe.c_str(), 0, nullptr, &small_icon, 1) > 0 &&
        small_icon != nullptr) {
      icon_ = small_icon;
      owns_icon_ = true;
    }
  }
  if (icon_ == nullptr) {
    icon_ = LoadIconW(nullptr, IDI_APPLICATION);
    owns_icon_ = false;
  }
}

void ForegroundTaskEverywherePlugin::ShowTrayIcon() {
  HWND hwnd = MainWindow();
  if (hwnd == nullptr) return;
  if (tray_added_) {
    UpdateTrayIcon();
    return;
  }
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = hwnd;
  data.uID = kTrayIconId;
  data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
  data.uCallbackMessage = kTrayMessage;
  data.hIcon = icon_;
  std::wstring tip = TrayTip();
  wcsncpy_s(data.szTip, tip.c_str(), _TRUNCATE);
  if (Shell_NotifyIconW(NIM_ADD, &data)) {
    tray_added_ = true;
    data.uVersion = NOTIFYICON_VERSION_4;
    Shell_NotifyIconW(NIM_SETVERSION, &data);
  }
}

void ForegroundTaskEverywherePlugin::UpdateTrayIcon() {
  if (!tray_added_) {
    ShowTrayIcon();
    return;
  }
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = MainWindow();
  data.uID = kTrayIconId;
  data.uFlags = NIF_ICON | NIF_TIP | NIF_SHOWTIP;
  data.hIcon = icon_;
  std::wstring tip = TrayTip();
  wcsncpy_s(data.szTip, tip.c_str(), _TRUNCATE);
  Shell_NotifyIconW(NIM_MODIFY, &data);
}

std::wstring ForegroundTaskEverywherePlugin::TrayTip() const {
  std::wstring first = title_;
  if (progress_state_ == 1) {
    first += L" (" + std::to_wstring(progress_value_ * 100 / progress_max_) + L"%)";
  } else if (progress_state_ == 2) {
    first += L" (\x2026)";
  }
  return text_.empty() ? first : first + L"\n" + text_;
}

// A notification-area balloon. Windows 10 and 11 show it as a regular
// notification (and keep it in the notification center), with no app
// registration needed. Clicking it sends NIN_BALLOONUSERCLICK.
void ForegroundTaskEverywherePlugin::ShowSystemNotification() {
  // Counted when asked for, like on macOS and Linux, so tests see it even
  // where the shell refuses balloons (no notification area, Focus Assist).
  notification_count_++;
  last_notification_title_ = title_;
  if (!tray_added_) return;
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = MainWindow();
  data.uID = kTrayIconId;
  data.uFlags = NIF_INFO;
  data.dwInfoFlags = NIIF_USER | NIIF_LARGE_ICON;
  data.hBalloonIcon = icon_;
  std::wstring title = title_.empty() ? std::wstring(L" ") : title_;
  std::wstring text = text_.empty() ? std::wstring(L" ") : text_;
  wcsncpy_s(data.szInfoTitle, title.c_str(), _TRUNCATE);
  wcsncpy_s(data.szInfo, text.c_str(), _TRUNCATE);
  if (!Shell_NotifyIconW(NIM_MODIFY, &data)) {
    OutputDebugStringW(L"foreground_task_everywhere: the notification was refused\n");
  }
}

// The progress on the app's taskbar button.
void ForegroundTaskEverywherePlugin::ApplyTaskbarProgress() {
  HWND hwnd = MainWindow();
  if (hwnd == nullptr) return;
  if (taskbar_ == nullptr) {
    if (progress_state_ == 0) return;
    if (FAILED(CoCreateInstance(CLSID_TaskbarList, nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&taskbar_)))) {
      taskbar_ = nullptr;
      return;
    }
    if (FAILED(taskbar_->HrInit())) {
      taskbar_->Release();
      taskbar_ = nullptr;
      return;
    }
  }
  if (progress_state_ == 1) {
    taskbar_->SetProgressState(hwnd, TBPF_NORMAL);
    taskbar_->SetProgressValue(hwnd, static_cast<ULONGLONG>(progress_value_),
                               static_cast<ULONGLONG>(progress_max_));
  } else if (progress_state_ == 2) {
    taskbar_->SetProgressState(hwnd, TBPF_INDETERMINATE);
  } else {
    taskbar_->SetProgressState(hwnd, TBPF_NOPROGRESS);
  }
}

void ForegroundTaskEverywherePlugin::RemoveTrayIcon() {
  if (!tray_added_) return;
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = MainWindow();
  data.uID = kTrayIconId;
  Shell_NotifyIconW(NIM_DELETE, &data);
  tray_added_ = false;
}

void ForegroundTaskEverywherePlugin::ShowTrayMenu() {
  HWND hwnd = MainWindow();
  if (hwnd == nullptr) return;
  HMENU menu = CreatePopupMenu();
  if (menu == nullptr) return;
  for (size_t i = 0; i < buttons_.size(); ++i) {
    AppendMenuW(menu, MF_STRING, kMenuFirstButton + static_cast<UINT>(i),
                buttons_[i].text.c_str());
  }
  bool has_items = !buttons_.empty();
  if (show_open_item_ || show_quit_item_) {
    if (has_items) AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    if (show_open_item_) {
      AppendMenuW(menu, MF_STRING, kMenuOpen, open_label_.c_str());
    }
    if (show_quit_item_) {
      AppendMenuW(menu, MF_STRING, kMenuQuit, quit_label_.c_str());
    }
  }
  POINT pt;
  GetCursorPos(&pt);
  // Needed so the menu closes when the user clicks elsewhere (KB135788).
  SetForegroundWindow(hwnd);
  UINT command = static_cast<UINT>(TrackPopupMenuEx(
      menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY, pt.x, pt.y, hwnd,
      nullptr));
  PostMessageW(hwnd, WM_NULL, 0, 0);
  DestroyMenu(menu);

  if (command == kMenuOpen) {
    ShowMainWindow();
    Invoke("onIndicatorPressed");
  } else if (command == kMenuQuit) {
    Invoke("onQuitRequested");
  } else if (command >= kMenuFirstButton &&
             command < kMenuFirstButton + buttons_.size()) {
    Invoke("onButtonPressed",
           std::make_unique<flutter::EncodableValue>(
               Utf8(buttons_[command - kMenuFirstButton].id)));
  }
}

std::optional<LRESULT> ForegroundTaskEverywherePlugin::HandleWindowProc(
    HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
  if (message == WM_CLOSE) {
    if (running_ && hide_on_close_ && !allow_close_) {
      HideMainWindow();
      return 0;
    }
    return std::nullopt;
  }
  if (message == taskbar_created_message_ && taskbar_created_message_ != 0) {
    // Explorer restarted: the icon is gone and must be added again.
    if (tray_added_) {
      tray_added_ = false;
      ShowTrayIcon();
    }
    return std::nullopt;
  }
  if (message == kTrayMessage) {
    switch (LOWORD(lparam)) {
      case NIN_SELECT:
      case NIN_KEYSELECT:
      case NIN_BALLOONUSERCLICK:
        ShowMainWindow();
        Invoke("onIndicatorPressed");
        break;
      case WM_CONTEXTMENU:
        ShowTrayMenu();
        break;
    }
    return 0;
  }
  return std::nullopt;
}

void ForegroundTaskEverywherePlugin::ShowMainWindow() {
  HWND hwnd = MainWindow();
  if (hwnd == nullptr) return;
  ShowWindow(hwnd, IsIconic(hwnd) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(hwnd);
}

void ForegroundTaskEverywherePlugin::HideMainWindow() {
  HWND hwnd = MainWindow();
  if (hwnd != nullptr) ShowWindow(hwnd, SW_HIDE);
}

void ForegroundTaskEverywherePlugin::Stop() {
  bool was_running = running_;
  running_ = false;
  progress_state_ = 0;
  ApplyTaskbarProgress();
  RemoveTrayIcon();
  SetKeepAwake(false);
  SetEfficiencyModeAllowed(true);
  SetLaunchAtLogin(false);
  // Without the icon a hidden window could not be reached any more.
  HWND hwnd = MainWindow();
  if (was_running && !allow_close_ && hwnd != nullptr && !IsWindowVisible(hwnd)) {
    ShowMainWindow();
  }
}

void ForegroundTaskEverywherePlugin::SetKeepAwake(bool on) {
  // ES_SYSTEM_REQUIRED keeps the machine from sleeping while idle; the
  // display may still turn off.
  SetThreadExecutionState(on ? (ES_CONTINUOUS | ES_SYSTEM_REQUIRED)
                             : ES_CONTINUOUS);
}

void ForegroundTaskEverywherePlugin::SetEfficiencyModeAllowed(bool allowed) {
  PROCESS_POWER_THROTTLING_STATE state = {};
  state.Version = PROCESS_POWER_THROTTLING_CURRENT_VERSION;
  // ControlMask set + StateMask clear = always run at full speed (no EcoQoS).
  // Both clear = let Windows decide again.
  state.ControlMask = allowed ? 0 : PROCESS_POWER_THROTTLING_EXECUTION_SPEED;
  state.StateMask = 0;
  SetProcessInformation(GetCurrentProcess(), ProcessPowerThrottling, &state,
                        sizeof(state));
}

void ForegroundTaskEverywherePlugin::SetLaunchAtLogin(bool on) {
  std::wstring name = RunValueName();
  if (on) {
    std::wstring value = L"\"" + ExecutablePath() + L"\" " + kAutostartFlag;
    LSTATUS status = RegSetKeyValueW(
        HKEY_CURRENT_USER, kRunKey, name.c_str(), REG_SZ, value.c_str(),
        static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t)));
    launch_at_login_registered_ = status == ERROR_SUCCESS;
  } else {
    // Remove only an entry we wrote (it carries our flag), also when it was
    // written by an earlier run of the app.
    wchar_t current[2048];
    DWORD size = sizeof(current);
    if (RegGetValueW(HKEY_CURRENT_USER, kRunKey, name.c_str(), RRF_RT_REG_SZ,
                     nullptr, current, &size) == ERROR_SUCCESS &&
        std::wstring(current).find(kAutostartFlag) != std::wstring::npos) {
      RegDeleteKeyValueW(HKEY_CURRENT_USER, kRunKey, name.c_str());
    }
    launch_at_login_registered_ = false;
  }
}

}  // namespace foreground_task_everywhere
