package io.github.developerashkan.foreground_task_everywhere.service

import android.content.Context
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.PluginRegistry
import io.flutter.embedding.engine.plugins.util.GeneratedPluginRegister

/**
 * The service's engine, without the plugins the app lists in
 * ForegroundTaskOptions.androidExcludedPlugins.
 *
 * flutter_foreground_task registered every plugin of the app in the service
 * engine, so destroying it called onDetachedFromEngine on plugins that keep
 * process-wide state (JPush, IM SDKs...) and broke them for the UI too
 * (upstream issues #353, #308, #326).
 */
class FilteredFlutterEngine(context: Context, private val excluded: Set<String>) :
    FlutterEngine(context, null, false) {

    private var filtered: PluginRegistry? = null

    override fun getPlugins(): PluginRegistry {
        val registry = super.getPlugins()
        return filtered ?: object : PluginRegistry by registry {
            override fun add(plugin: FlutterPlugin) {
                val name = plugin.javaClass.name
                if (name in excluded && !name.startsWith(OWN_PACKAGE)) {
                    Log.d(TAG, "Not registering $name in the service engine.")
                    return
                }
                registry.add(plugin)
            }

            override fun add(plugins: MutableSet<FlutterPlugin>) = plugins.forEach { add(it) }
        }.also { filtered = it }
    }

    /** Registers the app's plugins (the generated registrant) through the filter. */
    fun registerPlugins(): FilteredFlutterEngine {
        GeneratedPluginRegister.registerGeneratedPlugins(this)
        return this
    }

    companion object {
        private const val TAG = "FilteredFlutterEngine"
        private const val OWN_PACKAGE = "io.github.developerashkan.foreground_task_everywhere."
    }
}
