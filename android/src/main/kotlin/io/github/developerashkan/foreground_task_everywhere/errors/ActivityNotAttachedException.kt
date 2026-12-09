package io.github.developerashkan.foreground_task_everywhere.errors

class ActivityNotAttachedException :
    Exception("Cannot call method because Activity is not attached to FlutterEngine.")
