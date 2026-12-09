package io.github.developerashkan.foreground_task_everywhere

object RequestCode {
    // permissions
    const val REQUEST_NOTIFICATION_PERMISSION = 100

    // utils
    const val REQUEST_IGNORE_BATTERY_OPTIMIZATION = 200
    const val OPEN_IGNORE_BATTERY_OPTIMIZATION_SETTINGS = 201
    const val OPEN_SYSTEM_ALERT_WINDOW_SETTINGS = 202
    const val OPEN_ALARMS_AND_REMINDER_SETTINGS = 203

    // service
    const val SET_RESTART_SERVICE_ALARM = 300
    const val NOTIFICATION_PRESSED = 301
    const val NOTIFICATION_DISMISSED = 302

    // + the button's position
    const val NOTIFICATION_BUTTON_BASE = 1000
}
