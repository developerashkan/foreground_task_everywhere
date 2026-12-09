package io.github.developerashkan.foreground_task_everywhere.service

import android.content.Context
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

		val nIntent = Intent(context, ForegroundService::class.java)
		val argsMap = arguments as? Map<*, *>
		ForegroundServiceStatus.setData(context, ForegroundServiceAction.API_START)
		ForegroundServiceTypes.setData(context, argsMap)
		NotificationOptions.setData(context, argsMap)
		ForegroundTaskOptions.setData(context, argsMap)
		ForegroundTaskData.setData(context, argsMap)
		NotificationContent.setData(context, argsMap)
		ContextCompat.startForegroundService(context, nIntent)
	}

	/** Restart the foreground service. */
	fun restart(context: Context) {
		if (!isRunningService()) {
			throw ServiceNotStartedException()
		}

		val nIntent = Intent(context, ForegroundService::class.java)
		ForegroundServiceStatus.setData(context, ForegroundServiceAction.API_RESTART)
		ContextCompat.startForegroundService(context, nIntent)
	}

	/** Update the foreground service. */
	fun update(context: Context, arguments: Any?) {
		if (!isRunningService()) {
			throw ServiceNotStartedException()
		}

		val nIntent = Intent(context, ForegroundService::class.java)
		val argsMap = arguments as? Map<*, *>
		ForegroundServiceStatus.setData(context, ForegroundServiceAction.API_UPDATE)
		ForegroundTaskOptions.updateData(context, argsMap)
		ForegroundTaskData.updateData(context, argsMap)
		NotificationContent.updateData(context, argsMap)
		// Use startService instead of startForegroundService because the service
		// is already running in the foreground and we only need to deliver the
		// update command. This avoids the startForeground() contract requirement.
		context.startService(nIntent)
	}

	/** Stop the foreground service. */
	fun stop(context: Context) {
		if (!isRunningService()) {
			throw ServiceNotStartedException()
		}

		val nIntent = Intent(context, ForegroundService::class.java)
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

	/** Send data to TaskHandler. */
	fun sendData(data: Any?) {
		if (data != null) {
			ForegroundService.sendData(data)
		}
	}

	/** Returns whether the foreground service is running. */
	fun isRunningService(): Boolean = ForegroundService.isRunningServiceState.value
}
