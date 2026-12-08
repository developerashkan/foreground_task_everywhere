//
//  Generated file. Do not edit.
//

// clang-format off

#include "generated_plugin_registrant.h"

#include <foreground_task_everywhere/foreground_task_everywhere_plugin.h>

void fl_register_plugins(FlPluginRegistry* registry) {
  g_autoptr(FlPluginRegistrar) foreground_task_everywhere_registrar =
      fl_plugin_registry_get_registrar_for_plugin(registry, "ForegroundTaskEverywherePlugin");
  foreground_task_everywhere_plugin_register_with_registrar(foreground_task_everywhere_registrar);
}
