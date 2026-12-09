package io.github.developerashkan.foreground_task_everywhere.service

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Receives the notification's button presses and its dismissal.
 *
 * flutter_foreground_task sent them as implicit broadcasts to a receiver the
 * service registered at run time. Some phones (MIUI/HyperOS and others) hold
 * back implicit broadcasts like that, and a press that came while the service
 * was being recreated was lost, so onNotificationButtonPressed was not called
 * (upstream issues #322, #313). This receiver is declared in the manifest
 * (not exported) and the intents name it explicitly.
 */
class NotificationActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        ForegroundService.handleNotificationAction(action, intent.getStringExtra(EXTRA_DATA))
    }

    companion object {
        const val EXTRA_DATA = "intentData"
    }
}
