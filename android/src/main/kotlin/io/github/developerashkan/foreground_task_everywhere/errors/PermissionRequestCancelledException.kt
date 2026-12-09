package io.github.developerashkan.foreground_task_everywhere.errors

class PermissionRequestCancelledException :
    Exception("The permission request dialog was closed or the request was cancelled.")
