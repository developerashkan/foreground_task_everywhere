package io.github.developerashkan.foreground_task_everywhere.service

import android.content.Context
import android.content.Intent

/**
 * Intents to the service carry their own command.
 *
 * flutter_foreground_task 11.0.3 wrote the command to SharedPreferences and
 * sent an empty intent. When stop came right after start (or start right
 * after stop), both onStartCommand calls read the last command, so the
 * start was handled as a stop: startForeground() was never called and the
 * app crashed with ForegroundServiceDidNotStartInTimeException (upstream
 * issues #316, #382).
 */
object ServiceIntents {
    private const val PREFIX = "io.github.developerashkan.foreground_task_everywhere.extra."
    const val EXTRA_ACTION = PREFIX + "action"

    /** Set on intents sent with startForegroundService(). */
    const val EXTRA_FOREGROUND_REQUIRED = PREFIX + "foregroundRequired"

    fun create(context: Context, action: String, foregroundRequired: Boolean): Intent =
        Intent(context, ForegroundService::class.java).apply {
            putExtra(EXTRA_ACTION, action)
            putExtra(EXTRA_FOREGROUND_REQUIRED, foregroundRequired)
        }
}
