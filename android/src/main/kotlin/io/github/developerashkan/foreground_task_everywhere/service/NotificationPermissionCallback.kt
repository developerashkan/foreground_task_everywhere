package io.github.developerashkan.foreground_task_everywhere.service

import io.github.developerashkan.foreground_task_everywhere.models.NotificationPermission

interface NotificationPermissionCallback {
    fun onResult(permissionStatus: NotificationPermission)
    fun onError(exception: Exception)
}
