package io.github.developerashkan.foreground_task_everywhere.utils

import android.app.Activity
import android.app.ActivityManager
import android.app.ActivityManager.RunningAppProcessInfo
import android.app.ActivityOptions
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.util.Log
import android.view.WindowManager
import androidx.core.app.NotificationCompat
import io.github.developerashkan.foreground_task_everywhere.errors.NotSupportedException

/**
 * Utilities supported in the plugin.
 *
 * @author Dev-hwang
 * @version 1.0
 */
class PluginUtils {
    companion object {
        /** Returns whether the app is in the foreground. */
        fun isAppOnForeground(context: Context): Boolean {
            val am = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            val processes: MutableList<RunningAppProcessInfo> = am.runningAppProcesses
                    ?: return false

            val packageName = context.packageName
            for (process in processes) {
                if (process.importance == RunningAppProcessInfo.IMPORTANCE_FOREGROUND
                        && process.processName.equals(packageName)) {
                    return true
                }
            }

            return false
        }

        /** Minimize the app to the background. */
        fun minimizeApp(activity: Activity) {
            activity.moveTaskToBack(true)
        }

        /** Launch the app at [route] if it is not running otherwise open it. */
        /** For tests: whether the last launchApp showed the notification. */
        @Volatile
        var lastLaunchUsedNotification: Boolean = false
            private set

        private const val LAUNCH_CHANNEL_ID = "foreground_task_everywhere_launch"
        private const val LAUNCH_NOTIFICATION_ID = 0x0F7E

        /**
         * Opens the app. Returns false when Android does not allow it from the
         * background (Android 10+, no "Display over other apps" permission):
         * a "tap to open" notification is shown instead (upstream #301).
         */
        fun launchApp(context: Context, route: String?): Boolean {
            val pm = context.packageManager
            val launchIntent = pm.getLaunchIntentForPackage(context.packageName) ?: return false
            launchIntent.flags = Intent.FLAG_ACTIVITY_NEW_TASK
            if (route != null) {
                launchIntent.putExtra("route", route)
            }

            val allowed = Build.VERSION.SDK_INT < Build.VERSION_CODES.Q ||
                isAppOnForeground(context) || canDrawOverlays(context)
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    // Android 16 deprecates ..._ALLOWED and Android 17 asks apps
                    // to move to ..._ALLOW_IF_VISIBLE.
                    val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA) {
                        ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOW_IF_VISIBLE
                    } else {
                        @Suppress("DEPRECATION")
                        ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED
                    }
                    val options = ActivityOptions.makeBasic().apply {
                        pendingIntentBackgroundActivityStartMode = mode
                    }
                    context.startActivity(launchIntent, options.toBundle())
                } else {
                    context.startActivity(launchIntent)
                }
            } catch (e: Exception) {
                Log.w("PluginUtils", "startActivity failed: ${e.message}")
            }
            lastLaunchUsedNotification = !allowed
            if (!allowed) {
                showLaunchNotification(context, launchIntent)
            }
            return allowed
        }

        private fun showLaunchNotification(context: Context, launchIntent: Intent) {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                nm.getNotificationChannel(LAUNCH_CHANNEL_ID) == null) {
                nm.createNotificationChannel(
                    NotificationChannel(LAUNCH_CHANNEL_ID, "Open the app", NotificationManager.IMPORTANCE_HIGH)
                )
            }
            val pending = PendingIntent.getActivity(
                context, LAUNCH_NOTIFICATION_ID, launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val label = context.applicationInfo.loadLabel(context.packageManager).toString()
            val icon = context.applicationInfo.icon.takeIf { it != 0 } ?: android.R.drawable.ic_dialog_info
            val builder = NotificationCompat.Builder(context, LAUNCH_CHANNEL_ID)
                .setSmallIcon(icon)
                .setContentTitle(label)
                .setContentText("Tap to open")
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_CALL)
                .setAutoCancel(true)
                .setTimeoutAfter(60_000)
                .setContentIntent(pending)
            if (canUseFullScreenIntent(context, nm)) {
                builder.setFullScreenIntent(pending, true)
            }
            try {
                nm.notify(LAUNCH_NOTIFICATION_ID, builder.build())
            } catch (e: SecurityException) {
                Log.w("PluginUtils", "Could not show the launch notification: ${e.message}")
            }
        }

        private fun canUseFullScreenIntent(context: Context, nm: NotificationManager): Boolean {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return false
            val declared = context.checkSelfPermission(android.Manifest.permission.USE_FULL_SCREEN_INTENT) ==
                PackageManager.PERMISSION_GRANTED
            if (!declared) return false
            return Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE || nm.canUseFullScreenIntent()
        }

        /** Toggle on lockscreen visibility. */
        fun setOnLockScreenVisibility(activity: Activity, isVisible: Boolean) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                activity.setShowWhenLocked(isVisible)
            } else {
                if (isVisible) {
                    activity.window?.addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED)
                } else {
                    activity.window?.clearFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED)
                }
            }
        }

        /** Wake up the screen of a device that is turned off. */
        fun wakeUpScreen(context: Context) {
            val powerManager = context.getSystemService(Context.POWER_SERVICE) as PowerManager
            @Suppress("DEPRECATION")
            val serviceFlag = PowerManager.SCREEN_BRIGHT_WAKE_LOCK
                    .or(PowerManager.ACQUIRE_CAUSES_WAKEUP)
                    .or(PowerManager.ON_AFTER_RELEASE)

            // Held for 3 s and released by its timeout. flutter_foreground_task
            // released it right after acquiring, which some phones (HyperOS)
            // treated as never turning the screen on (upstream #317).
            val newWakeLock = powerManager.newWakeLock(serviceFlag, "PluginUtils:WakeLock")
            newWakeLock.setReferenceCounted(false)
            newWakeLock.acquire(3000)
        }

        /** Returns whether the app has been excluded from battery optimization. */
        fun isIgnoringBatteryOptimizations(context: Context): Boolean {
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val powerManager = context.getSystemService(Context.POWER_SERVICE) as PowerManager
                powerManager.isIgnoringBatteryOptimizations(context.packageName)
            } else {
                true
            }
        }

        /** Open the settings page where you can set ignore battery optimization. */
        fun openIgnoreBatteryOptimizationSettings(activity: Activity, requestCode: Int) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val intent = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                activity.startActivityForResult(intent, requestCode)
            } else {
                throw NotSupportedException("only supports Android 6.0+")
            }
        }

        /** Request to ignore battery optimization. */
        fun requestIgnoreBatteryOptimization(activity: Activity, requestCode: Int) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val intent = Intent(
                    Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.parse("package:" + activity.packageName)
                )
                activity.startActivityForResult(intent, requestCode)
            } else {
                throw NotSupportedException("only supports Android 6.0+")
            }
        }

        /** Returns whether the "android.permission.SYSTEM_ALERT_WINDOW" permission was granted. */
        fun canDrawOverlays(context: Context): Boolean {
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                Settings.canDrawOverlays(context)
            } else {
                true
            }
        }

        /** Open the settings page where you can allow/deny the "android.permission.SYSTEM_ALERT_WINDOW" permission. */
        fun openSystemAlertWindowSettings(activity: Activity, requestCode: Int) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val intent = Intent(
                    Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                    Uri.parse("package:" + activity.packageName)
                )
                activity.startActivityForResult(intent, requestCode)
            } else {
                throw NotSupportedException("only supports Android 6.0+")
            }
        }

        /** Returns whether the "android.permission.SCHEDULE_EXACT_ALARM" permission is granted. */
        fun canScheduleExactAlarms(context: Context): Boolean {
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
                alarmManager.canScheduleExactAlarms()
            } else {
                true
            }
        }

        /** Open the alarms & reminders settings page. */
        fun openAlarmsAndRemindersSettings(activity: Activity, requestCode: Int) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val intent = Intent(
                    Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                    Uri.parse("package:" + activity.packageName)
                )
                activity.startActivityForResult(intent, requestCode)
            } else {
                throw NotSupportedException("only supports Android 12.0+")
            }
        }
    }
}
