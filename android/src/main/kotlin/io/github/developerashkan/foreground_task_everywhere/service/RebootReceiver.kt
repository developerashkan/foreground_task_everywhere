package io.github.developerashkan.foreground_task_everywhere.service

import android.app.ForegroundServiceStartNotAllowedException
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log
import androidx.core.content.ContextCompat
import io.github.developerashkan.foreground_task_everywhere.models.ForegroundServiceAction
import io.github.developerashkan.foreground_task_everywhere.models.ForegroundServiceStatus
import io.github.developerashkan.foreground_task_everywhere.models.ForegroundTaskOptions
import io.github.developerashkan.foreground_task_everywhere.models.ForegroundServiceTypes
import io.github.developerashkan.foreground_task_everywhere.utils.ServiceTypePermissions
import io.github.developerashkan.foreground_task_everywhere.utils.ForegroundServiceUtils

/**
 * The receiver that receives the BOOT_COMPLETED and MY_PACKAGE_REPLACED intent.
 *
 * @author Dev-hwang
 * @version 1.0
 */
class RebootReceiver : BroadcastReceiver() {
    companion object {
        private val TAG = RebootReceiver::class.java.simpleName
    }

    override fun onReceive(context: Context?, intent: Intent?) {
        if (context == null || intent == null) return

        // Ignore autoRunOnBoot option when android:stopWithTask is set to true.
        if (ForegroundServiceUtils.isSetStopWithTaskFlag(context)) {
            return
        }

        // Ignore autoRunOnBoot option when service is stopped by developer.
        val serviceStatus = ForegroundServiceStatus.getData(context)
        if (serviceStatus.isCorrectlyStopped()) {
            return
        }

        val options = ForegroundTaskOptions.getData(context)

        // Check whether to start the service at boot intent.
        if ((intent.action == Intent.ACTION_BOOT_COMPLETED ||
                intent.action == "android.intent.action.QUICKBOOT_POWERON") && options.autoRunOnBoot) {
            return startForegroundService(context)
        }

        // Check whether to start the service on my package replaced intent.
        if (intent.action == Intent.ACTION_MY_PACKAGE_REPLACED && options.autoRunOnMyPackageReplaced) {
            return startForegroundService(context)
        }
    }

    private fun startForegroundService(context: Context) {
        // Android 15 does not let BOOT_COMPLETED start some service types, and
        // Android 14 needs their permissions: start only with the allowed ones.
        val requested = ServiceTypePermissions.resolve(context, ForegroundServiceTypes.getData(context).value)
        if (requested != 0 && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val allowed = ServiceTypePermissions.bootAllowed(ServiceTypePermissions.granted(context, requested))
            if (allowed == 0) {
                Log.w(TAG, "None of the service types may be started at boot; not starting.")
                return
            }
            ForegroundServiceTypes.setValue(context, allowed)
        }
        try {
            val nIntent = ServiceIntents.create(context, ForegroundServiceAction.REBOOT, true)
            ForegroundServiceStatus.setData(context, ForegroundServiceAction.REBOOT)
            ContextCompat.startForegroundService(context, nIntent)
        } catch (e: Exception) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && e is ForegroundServiceStartNotAllowedException) {
                Log.e(TAG, "Foreground service start not allowed exception: ${e.message}")
            } else {
                Log.e(TAG, e.message, e)
            }
        }
    }
}
