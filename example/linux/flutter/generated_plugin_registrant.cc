//
//  Generated file. Do not edit.
//

// clang-format off

#include "generated_plugin_registrant.h"

#include <fluent_tts/fluent_tts_plugin.h>

void fl_register_plugins(FlPluginRegistry* registry) {
  g_autoptr(FlPluginRegistrar) fluent_tts_registrar =
      fl_plugin_registry_get_registrar_for_plugin(registry, "FluentTtsPlugin");
  fluent_tts_plugin_register_with_registrar(fluent_tts_registrar);
}
