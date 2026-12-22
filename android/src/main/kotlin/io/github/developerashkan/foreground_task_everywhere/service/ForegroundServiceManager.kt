package io.github.developerashkan.foreground_task_everywhere.service

import android.content.Context
import android.os.Build
import android.content.ComponentName
import android.content.pm.PackageManager
import android.util.Log
import io.github.developerashkan.foreground_task_everywhere.utils.ManifestCheck
import io.github.developerashkan.foreground_task_everywhere.utils.ServiceTypePermissions
import android.content.Intent
import androidx.core.content.ContextCompat
import io.github.developerashkan.foreground_task_everywhere.errors.ServiceAlreadyStartedException
import io.github.developerashkan.foreground_task_everywhere.errors.ServiceNotStartedException
import io.github.developerashkan.foreground_task_everywhere.models.ForegroundServiceAction
import io.github.developerashkan.foreground_task_everywhere.models.ForegroundServiceStatus
import io.github.developerashkan.foreground_task_everywhere.models.ForegroundServiceTypes
import io.github.developerashkan.foreground_task_everywhere.models.ForegroundTaskData
import io.github.developerashkan.foreground_task_everywhere.models.ForegroundTaskOptions
import io.github.developerashkan.foreground_task_everywhere.models.NotificationContent
import io.github.developerashkan.foreground_task_everywhere.models.NotificationOptions

/**
 * A class that provides foreground service control and management functions.
 *
 * @author Dev-hwang
 * @version 1.0
 */
class ForegroundServiceManager {
	/** Start the foreground service. */
	fun start(context: Context, arguments: Any?) {
		if (isRunningService()) {
			throw ServiceAlreadyStartedException()
		}

		ManifestCheck.logProblems(context)
		if (!ManifestCheck.isServiceDeclared(context)) {
			// startForegroundService() would do nothing and the caller would
			// only see a timeout.
			throw IllegalStateException(ManifestCheck.problems(context).joinToString(" "))
		}

		val argsMap = arguments as? Map<*, *>
		ForegroundServiceTypes.setData(context, argsMap)
		checkServiceTypes(context)
		val nIntent = ServiceIntents.create(context, ForegroundServiceAction.API_START, true)
		ForegroundServiceStatus.setData(context, ForegroundServiceAction.API_START)
		NotificationOptions.setData(context, argsMap)
		ForegroundTaskOptions.setData(context, argsMap)
		ForegroundTaskData.setData(context, argsMap)
		NotificationContent.setData(context, argsMap)
		warnIfBootReceiverMissing(context)
		ContextCompat.startForegroundService(context, nIntent)
	}

	private fun warnIfBootReceiverMissing(context: Context) {
		val options = ForegroundTaskOptions.getData(context)
		if (!options.autoRunOnBoot && !options.autoRunOnMyPackageReplaced) return
		try {
			context.packageManager.getReceiverInfo(ComponentName(context, RebootReceiver::class.java), 0)
		} catch (e: PackageManager.NameNotFoundException) {
			Log.w("ForegroundServiceManager", "autoRunOnBoot / autoRunOnMyPackageReplaced need " +
				"RebootReceiver and RECEIVE_BOOT_COMPLETED in your AndroidManifest.xml (see the README).")
		}
	}

	/** Restart the foreground service. */
	fun restart(context: Context) {
		if (!isRunningService()) {
			throw ServiceNotStartedException()
		}

		val nIntent = ServiceIntents.create(context, ForegroundServiceAction.API_RESTART, true)
		ForegroundServiceStatus.setData(context, ForegroundServiceAction.API_RESTART)
		ContextCompat.startForegroundService(context, nIntent)
	}

	/** Update the foreground service. */
	fun update(context: Context, arguments: Any?) {
		if (!isRunningService()) {
			throw ServiceNotStartedException()
		}

		val nIntent = ServiceIntents.create(context, ForegroundServiceAction.API_UPDATE, false)
		val argsMap = arguments as? Map<*, *>
		ForegroundServiceStatus.setData(context, ForegroundServiceAction.API_UPDATE)
		ForegroundServiceTypes.updateData(context, argsMap)
		ForegroundTaskOptions.updateData(context, argsMap)
		ForegroundTaskData.updateData(context, argsMap)
		NotificationContent.updateData(context, argsMap)
		// Use startService instead of startForegroundService because the service
		// is already running in the foreground and we only need to deliver the
		// update command. This avoids the startForeground() contract requirement.
		try {
			context.startService(nIntent)
		} catch (e: IllegalStateException) {
			// The notification is hidden (setAndroidNotificationVisible(false))
			// and the app is in the background: Android no longer lets the app
			// reach a background service, and will stop it soon.
			throw ServiceNotStartedException()
		}
	}

	/** Stop the foreground service. */
	fun stop(context: Context) {
		if (!isRunningService()) {
			throw ServiceNotStartedException()
		}

		val nIntent = ServiceIntents.create(context, ForegroundServiceAction.API_STOP, false)
		ForegroundServiceStatus.setData(context, ForegroundServiceAction.API_STOP)
		ForegroundServiceTypes.clearData(context)
		NotificationOptions.clearData(context)
		ForegroundTaskOptions.clearData(context)
		ForegroundTaskData.clearData(context)
		NotificationContent.clearData(context)
		// Use startService instead of startForegroundService because the service
		// is already running in the foreground and we only need to deliver the
		// stop command. This avoids the startForeground() contract requirement.
		context.startService(nIntent)
	}

	/**
	 * Fails the start when none of the requested service types is allowed
	 * (Android 14+), instead of letting the service crash the app later.
	 */
	private fun checkServiceTypes(context: Context) {
		if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) return
		val requested = ServiceTypePermissions.resolve(context, ForegroundServiceTypes.getData(context).value)
		if (requested == 0) return
		if (ServiceTypePermissions.granted(context, requested) == 0) {
			ForegroundServiceTypes.clearData(context)
			throw SecurityException(
				"None of the foreground service types can be started: declare their " +
				"FOREGROUND_SERVICE_* permissions and grant their runtime permissions first.")
		}
	}

	/** Send data to TaskHandler. */
	fun sendData(data: Any?) {
		if (data != null) {
			ForegroundService.sendData(data)
		}
	}

	/** Returns whether the foreground service is running. */
	fun isRunningService(): Boolean = ForegroundService.isRunningServiceState.value
}
