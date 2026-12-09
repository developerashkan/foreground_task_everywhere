package io.github.developerashkan.foreground_task_everywhere.service

/** ServiceProvider */
interface ServiceProvider {
	fun getNotificationPermissionManager(): NotificationPermissionManager
	fun getForegroundServiceManager(): ForegroundServiceManager
}
