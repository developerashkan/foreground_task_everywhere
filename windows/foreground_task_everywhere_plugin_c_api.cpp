#include "include/foreground_task_everywhere/foreground_task_everywhere_plugin_c_api.h"

#include <flutter/plugin_registrar_windows.h>

#include "foreground_task_everywhere_plugin.h"

void ForegroundTaskEverywherePluginCApiRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar) {
  foreground_task_everywhere::ForegroundTaskEverywherePlugin::RegisterWithRegistrar(
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar));
}
