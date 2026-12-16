package io.github.developerashkan.foreground_task_everywhere.service

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.github.developerashkan.foreground_task_everywhere.FlutterForegroundTaskLifecycleListener
import io.github.developerashkan.foreground_task_everywhere.FlutterForegroundTaskStarter
import io.github.developerashkan.foreground_task_everywhere.models.ForegroundServiceAction
import io.github.developerashkan.foreground_task_everywhere.models.ForegroundServiceStatus
import io.github.developerashkan.foreground_task_everywhere.models.ForegroundTaskData
import io.github.developerashkan.foreground_task_everywhere.models.ForegroundTaskOptions
import io.github.developerashkan.foreground_task_everywhere.models.ForegroundTaskEventAction
import io.github.developerashkan.foreground_task_everywhere.models.ForegroundTaskEventType
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.embedding.engine.loader.FlutterLoader
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.FlutterCallbackInformation
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class ForegroundTask(
    context: Context,
    private val serviceStatus: ForegroundServiceStatus,
    private val taskData: ForegroundTaskData,
    private var taskEventAction: ForegroundTaskEventAction,
    private val taskLifecycleListener: FlutterForegroundTaskLifecycleListener,
    /** Called when the Dart task does not start in time (see [START_TIMEOUT_MS]). */
    private val onStartTimeout: (() -> Unit)? = null,
    /** Called when the task callback cannot be found (see below). */
    private val onCallbackMissing: (() -> Unit)? = null,
) : MethodChannel.MethodCallHandler {
    companion object {
        private val TAG = ForegroundTask::class.java.simpleName

        private const val ACTION_TASK_START = "onStart"
        private const val ACTION_TASK_REPEAT_EVENT = "onRepeatEvent"
        private const val ACTION_TASK_DESTROY = "onDestroy"

        /** How long the Dart side may take to call "start" after the engine runs. */
        const val START_TIMEOUT_MS = 20_000L

        /** How long onDestroy may take before the engine is destroyed anyway. */
        const val DESTROY_TIMEOUT_MS = 5_000L
    }

    private val flutterEngine: FlutterEngine
    private val flutterLoader: FlutterLoader
    private val backgroundChannel: MethodChannel
    private var repeatTask: Job? = null
    private var isDestroyed: Boolean = false
    private var isEngineDestroyed: Boolean = false
    private var isStarted: Boolean = false
    private val handler = Handler(Looper.getMainLooper())

    // A task whose Dart side never starts (bad callback handle, an exception
    // before setTaskHandler, a stuck engine) used to leave a "zombie"
    // service: notification shown, nothing running (upstream issue #340).
    private val startWatchdog = Runnable {
        if (!isStarted && !isDestroyed) {
            Log.e(TAG, "The task did not start within ${START_TIMEOUT_MS / 1000} s.")
            onStartTimeout?.invoke()
        }
    }

    init {
        // create flutter engine
        val excluded = ForegroundTaskOptions.getExcludedPlugins(context)
        flutterEngine = if (excluded.isEmpty()) {
            FlutterEngine(context)
        } else {
            FilteredFlutterEngine(context, excluded).registerPlugins()
        }
        flutterLoader = FlutterInjector.instance().flutterLoader()
        if (!flutterLoader.initialized()) {
            flutterLoader.startInitialization(context)
        }
        flutterLoader.ensureInitializationComplete(context, null)
        taskLifecycleListener.onEngineCreate(flutterEngine)

        // create background channel
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        backgroundChannel = MethodChannel(messenger, "foreground_task_everywhere/background")
        backgroundChannel.setMethodCallHandler(this)

        // execute callback
        val callbackHandle = taskData.callbackHandle
        if (callbackHandle != null) {
            val bundlePath = flutterLoader.findAppBundlePath()
            val callbackInfo = FlutterCallbackInformation.lookupCallbackInformation(callbackHandle)
            if (callbackInfo == null) {
                // Happens when the stored handle no longer matches the app,
                // e.g. after an update from the Play Store (upstream #366),
                // or when the function is not marked as an entry point.
                Log.e(TAG, "The task callback was not found. Is it a top-level or static " +
                    "function with @pragma('vm:entry-point')?")
                handler.post { onCallbackMissing?.invoke() }
            } else {
                val dartCallback = DartExecutor.DartCallback(context.assets, bundlePath, callbackInfo)
                flutterEngine.dartExecutor.executeDartCallback(dartCallback)
                handler.postDelayed(startWatchdog, START_TIMEOUT_MS)
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> {
                start()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun start() {
        isStarted = true
        handler.removeCallbacks(startWatchdog)
        runIfNotDestroyed {
            runIfCallbackHandleExists {
                val serviceAction = serviceStatus.action
                val starter = if (serviceAction == ForegroundServiceAction.API_START ||
                    serviceAction == ForegroundServiceAction.API_RESTART ||
                    serviceAction == ForegroundServiceAction.API_UPDATE) {
                    FlutterForegroundTaskStarter.DEVELOPER
                } else {
                    FlutterForegroundTaskStarter.SYSTEM
                }

                backgroundChannel.invokeMethod(ACTION_TASK_START, starter.ordinal) {
                    runIfNotDestroyed {
                        startRepeatTask()
                    }
                }
                taskLifecycleListener.onTaskStart(starter)
            }
        }
    }

    private fun invokeTaskRepeatEvent() {
        backgroundChannel.invokeMethod(ACTION_TASK_REPEAT_EVENT, null)
        taskLifecycleListener.onTaskRepeatEvent()
    }

    private fun startRepeatTask() {
        stopRepeatTask()

        val type = taskEventAction.type
        val interval = taskEventAction.interval

        if (type == ForegroundTaskEventType.NOTHING) {
            return
        }

        if (type == ForegroundTaskEventType.ONCE) {
            invokeTaskRepeatEvent()
            return
        }

        repeatTask = CoroutineScope(Dispatchers.Default).launch {
            while (true) {
                delay(interval)
                withContext(Dispatchers.Main) {
                    try {
                        invokeTaskRepeatEvent()
                    } catch (e: Exception) {
                        Log.e(TAG, "repeatTask", e)
                    }
                }
            }
        }
    }

    private fun stopRepeatTask() {
        repeatTask?.cancel()
        repeatTask = null
    }

    fun invokeMethod(method: String, data: Any?) {
        runIfNotDestroyed {
            backgroundChannel.invokeMethod(method, data)
        }
    }

    fun update(taskEventAction: ForegroundTaskEventAction) {
        runIfNotDestroyed {
            runIfCallbackHandleExists {
                this.taskEventAction = taskEventAction
                startRepeatTask()
            }
        }
    }

    fun destroy(isTimeout: Boolean, reason: String? = null) {
        runIfNotDestroyed {
            stopRepeatTask()
            handler.removeCallbacks(startWatchdog)

            // A Dart side that is still starting may call "start" now; answer it
            // instead of throwing MissingPluginException (upstream issue #327).
            backgroundChannel.setMethodCallHandler { _, result -> result.success(null) }
            if (taskData.callbackHandle == null) {
                taskLifecycleListener.onEngineWillDestroy()
                destroyEngine()
            } else {
                val args = mapOf(
                    "isTimeout" to isTimeout,
                    "reason" to (reason ?: if (isTimeout) "timeout" else "stopped"),
                )
                backgroundChannel.invokeMethod(ACTION_TASK_DESTROY, args) {
                    destroyEngine()
                }
                // If onDestroy never answers (it threw, hangs or the isolate is
                // gone) the engine and every plugin registered in it used to
                // leak, until Android refused more receivers (upstream #373).
                handler.postDelayed({
                    if (!isEngineDestroyed) {
                        Log.w(TAG, "onDestroy did not finish within ${DESTROY_TIMEOUT_MS / 1000} s; " +
                            "destroying the engine.")
                        destroyEngine()
                    }
                }, DESTROY_TIMEOUT_MS)
                taskLifecycleListener.onTaskDestroy()
                taskLifecycleListener.onEngineWillDestroy()
            }

            isDestroyed = true
        }
    }

    private fun destroyEngine() {
        if (isEngineDestroyed) return
        isEngineDestroyed = true
        backgroundChannel.setMethodCallHandler(null)
        flutterEngine.destroy()
    }

    private fun runIfCallbackHandleExists(call: () -> Unit) {
        if (taskData.callbackHandle == null) {
            return
        }
        call()
    }

    private fun runIfNotDestroyed(call: () -> Unit) {
        if (isDestroyed) {
            return
        }
        call()
    }

    private fun MethodChannel.invokeMethod(method: String, data: Any?, onComplete: () -> Unit = {}) {
        val callback = object : MethodChannel.Result {
            override fun success(result: Any?) {
                onComplete()
            }

            override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
                onComplete()
            }

            override fun notImplemented() {
                onComplete()
            }
        }
        invokeMethod(method, data, callback)
    }
}
