package io.github.developerashkan.foreground_task_everywhere.utils

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import io.github.developerashkan.foreground_task_everywhere.service.ForegroundService

/**
 * Catches AndroidManifest.xml mistakes that otherwise fail silently or crash
 * later, mostly from moving an app over from flutter_foreground_task:
 *
 * - Its README has apps declare `com.pravera.flutter_foreground_task...`
 *   components. Those classes are not in this package: when Android starts
 *   one (a boot or package-replaced broadcast, a service restart), the app
 *   crashes with ClassNotFoundException "Unable to instantiate receiver"
 *   (upstream issue #360).
 * - Without this package's ForegroundService declared, startForegroundService()
 *   does nothing and startService only times out.
 */
object ManifestCheck {
    private const val TAG = "ForegroundTaskManifest"
    private const val OLD_PREFIX = "com.pravera.flutter_foreground_task."

    /** Enabled components of the app that point at flutter_foreground_task classes. */
    fun staleComponents(context: Context): List<String> {
        val flags = PackageManager.GET_SERVICES or PackageManager.GET_RECEIVERS or
            PackageManager.GET_ACTIVITIES or PackageManager.GET_PROVIDERS
        val info = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.packageManager.getPackageInfo(
                    context.packageName, PackageManager.PackageInfoFlags.of(flags.toLong()))
            } else {
                @Suppress("DEPRECATION")
                context.packageManager.getPackageInfo(context.packageName, flags)
            }
        } catch (e: Exception) {
            return emptyList()
        }
        val names = mutableListOf<String>()
        info.services?.forEach { names.add(it.name) }
        info.receivers?.forEach { names.add(it.name) }
        info.activities?.forEach { names.add(it.name) }
        info.providers?.forEach { names.add(it.name) }
        return names.filter { it.startsWith(OLD_PREFIX) }.sorted()
    }

    fun isServiceDeclared(context: Context): Boolean = try {
        context.packageManager.getServiceInfo(ComponentName(context, ForegroundService::class.java), 0)
        true
    } catch (e: PackageManager.NameNotFoundException) {
        false
    }

    /** What is wrong, one sentence each; empty when nothing is. */
    fun problems(context: Context): List<String> {
        val result = mutableListOf<String>()
        val stale = staleComponents(context)
        if (stale.isNotEmpty()) {
            result.add("AndroidManifest.xml still declares flutter_foreground_task components " +
                "(${stale.joinToString()}). Their classes are not in this package, so the app " +
                "crashes when Android starts one. Remove them or rename them to " +
                "io.github.developerashkan.foreground_task_everywhere (see the README).")
        }
        if (!isServiceDeclared(context)) {
            result.add("AndroidManifest.xml does not declare " +
                "io.github.developerashkan.foreground_task_everywhere.service.ForegroundService " +
                "(see the README).")
        }
        return result
    }

    /** Logs [problems] once per process. */
    @Volatile private var logged = false

    fun logProblems(context: Context) {
        if (logged) return
        logged = true
        for (p in problems(context)) Log.e(TAG, p)
    }
}
