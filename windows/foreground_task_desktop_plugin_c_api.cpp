#include "include/foreground_task_desktop/foreground_task_desktop_plugin_c_api.h"

#include <flutter/plugin_registrar_windows.h>

#include "foreground_task_desktop_plugin.h"

void ForegroundTaskDesktopPluginCApiRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar) {
  foreground_task_desktop::ForegroundTaskDesktopPlugin::RegisterWithRegistrar(
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar));
}
