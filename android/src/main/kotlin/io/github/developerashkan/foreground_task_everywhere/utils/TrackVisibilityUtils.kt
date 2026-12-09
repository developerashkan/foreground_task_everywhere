package io.github.developerashkan.foreground_task_everywhere.utils

import android.app.*
import android.os.*

/**
 * Calls back when the app's UI is really gone: the last activity was
 * destroyed because it finished (back button, finish()), not because it
 * was paused, stopped, covered by a dialog or recreated for a configuration
 * change. Swiping the app away from recents is handled by
 * ForegroundService.onTaskRemoved.
 *
 * flutter_foreground_task 11.0.3 called back on the first onActivityPaused,
 * so `stopWithTask: true` stopped the service as soon as the app went to the
 * background or the screen turned off (upstream issue #404).
 */
object TrackVisibilityUtils : Application.ActivityLifecycleCallbacks {
    private var application: Application? = null
    private val alive = HashSet<Int>()
    private var onAllGone: (() -> Unit)? = null

    fun install(application: Application, callback: () -> Unit) {
        onAllGone = callback
        if (this.application == null) {
            this.application = application
            application.registerActivityLifecycleCallbacks(this)
        }
    }

    /** Removes the callback; the service calls this when it is destroyed. */
    fun uninstall() {
        onAllGone = null
        application?.unregisterActivityLifecycleCallbacks(this)
        application = null
        alive.clear()
    }

    override fun onActivityCreated(a: Activity, b: Bundle?) {
        alive.add(System.identityHashCode(a))
    }

    override fun onActivityDestroyed(a: Activity) {
        alive.remove(System.identityHashCode(a))
        if (alive.isEmpty() && a.isFinishing && !a.isChangingConfigurations) {
            onAllGone?.invoke()
        }
    }

    override fun onActivityStarted(activity: Activity) {}
    override fun onActivityResumed(activity: Activity) {
        // Activities created before install() are tracked from here on.
        alive.add(System.identityHashCode(activity))
    }
    override fun onActivityPaused(activity: Activity) {}
    override fun onActivityStopped(activity: Activity) {}
    override fun onActivitySaveInstanceState(a: Activity, b: Bundle) {}
}
