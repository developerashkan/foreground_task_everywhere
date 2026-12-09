package io.github.developerashkan.foreground_task_everywhere.models

import org.json.JSONObject

/** A progress bar in the notification (idea of upstream PR #394). */
data class NotificationProgress(
    val max: Int,
    val progress: Int,
    val indeterminate: Boolean
) {
    /** NotificationProgress.none() on the Dart side: no bar. */
    val isShown: Boolean get() = indeterminate || max > 0

    companion object {
        fun fromJsonString(json: String): NotificationProgress {
            val obj = JSONObject(json)
            return NotificationProgress(
                max = obj.optInt("max", 0),
                progress = obj.optInt("progress", 0),
                indeterminate = obj.optBoolean("indeterminate", false)
            )
        }
    }
}
