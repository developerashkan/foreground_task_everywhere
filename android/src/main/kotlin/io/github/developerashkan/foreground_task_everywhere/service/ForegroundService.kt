package io.github.developerashkan.foreground_task_everywhere.service

import android.annotation.SuppressLint
import android.app.*
import android.content.*
import android.content.pm.PackageManager
import android.graphics.Color
import android.net.wifi.WifiManager
import android.os.*
import android.text.Spannable
import android.text.SpannableString
import android.text.style.ForegroundColorSpan
import android.util.Log
import androidx.annotation.RequiresApi
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import io.github.developerashkan.foreground_task_everywhere.FlutterForegroundTaskLifecycleListener
import io.github.developerashkan.foreground_task_everywhere.RequestCode
import io.github.developerashkan.foreground_task_everywhere.models.*
import io.github.developerashkan.foreground_task_everywhere.utils.*
import io.github.developerashkan.foreground_task_everywhere.PreferencesKey as PrefsKey
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update

/**
 * A service class for implementing foreground service.
 *
 * @author Dev-hwang
 * @version 1.0
 */
class ForegroundService : Service() {
    companion object {
        private val TAG = ForegroundService::class.java.simpleName

        private const val ACTION_NOTIFICATION_PRESSED = "onNotificationPressed"
        private const val ACTION_NOTIFICATION_DISMISSED = "onNotificationDismissed"
        private const val ACTION_NOTIFICATION_BUTTON_PRESSED = "onNotificationButtonPressed"
        private const val ACTION_RECEIVE_DATA = "onReceiveData"
        private const val INTENT_DATA_NAME = "intentData"

        private val _isRunningServiceState = MutableStateFlow(false)
        val isRunningServiceState = _isRunningServiceState.asStateFlow()

        private var task: ForegroundTask? = null
        private var taskLifecycleListeners = ForegroundTaskLifecycleListeners()

        fun addTaskLifecycleListener(listener: FlutterForegroundTaskLifecycleListener) {
            taskLifecycleListeners.addListener(listener)
        }

        fun removeTaskLifecycleListener(listener: FlutterForegroundTaskLifecycleListener) {
            taskLifecycleListeners.removeListener(listener)
        }

        fun handleNotificationContentIntent(intent: Intent?) {
            if (intent == null) return

            try {
                // Check if the given intent is a LaunchIntent.
                val isLaunchIntent = (intent.action == Intent.ACTION_MAIN) &&
                        (intent.categories?.contains(Intent.CATEGORY_LAUNCHER) == true)
                if (!isLaunchIntent) return

                val data = intent.getStringExtra(INTENT_DATA_NAME)
                if (data == ACTION_NOTIFICATION_PRESSED) {
                    task?.invokeMethod(data, null)
                }
            } catch (e: Exception) {
                Log.e(TAG, e.message, e)
            }
        }

        fun sendData(data: Any?) {
            if (isRunningServiceState.value) {
                task?.invokeMethod(ACTION_RECEIVE_DATA, data)
            }
        }

        private var instance: ForegroundService? = null

        /** From [NotificationActionReceiver]: a button press or a dismissal. */
        fun handleNotificationAction(action: String, data: String?) {
            if (action != ACTION_NOTIFICATION_BUTTON_PRESSED &&
                action != ACTION_NOTIFICATION_DISMISSED) return
            if (!isRunningServiceState.value) return
            task?.invokeMethod(action, data)
        }

        /** setAndroidNotificationVisible on the Dart side (upstream #306). */
        fun setNotificationVisible(visible: Boolean): Boolean =
            instance?.setNotificationVisibleInternal(visible) ?: false

        val isNotificationVisible: Boolean
            get() = isRunningServiceState.value && instance?.isForeground == true

        /** For tests: the notification and channel as Android has them. */
        fun debugNotificationInfo(context: Context): Map<String, Any?> {
            val service = instance
            val info = mutableMapOf<String, Any?>(
                "running" to isRunningServiceState.value,
                "visible" to isNotificationVisible,
                "launchUsedNotification" to PluginUtils.lastLaunchUsedNotification
            )
            if (service == null) return info
            val notification = service.lastNotification
            if (notification != null) {
                info["progressMax"] = notification.extras.getInt(Notification.EXTRA_PROGRESS_MAX, 0)
                info["progress"] = notification.extras.getInt(Notification.EXTRA_PROGRESS, 0)
                info["indeterminate"] =
                    notification.extras.getBoolean(Notification.EXTRA_PROGRESS_INDETERMINATE, false)
                info["buttons"] = notification.actions?.size ?: 0
                info["style"] = notification.extras.getString(Notification.EXTRA_TEMPLATE)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val nm = context.getSystemService(NotificationManager::class.java)
                val channel = nm.getNotificationChannel(service.notificationOptions.channelId)
                info["channelImportance"] = channel?.importance
                info["channelSound"] = channel?.sound != null
            }
            return info
        }

        /** For tests: sends the PendingIntent of button [id], as a tap does. */
        fun debugPressNotificationButton(id: String): Boolean {
            val service = instance ?: return false
            val notification = service.lastNotification ?: return false
            val index = service.notificationContent.buttons.indexOfFirst { it.id == id }
            val actions = notification.actions ?: return false
            if (index < 0 || index >= actions.size) return false
            return try {
                actions[index].actionIntent.send()
                true
            } catch (e: Exception) {
                Log.e(TAG, e.message, e)
                false
            }
        }
    }

    // The last notification built, for the debug helpers above.
    private var lastNotification: Notification? = null

    // Hidden with setAndroidNotificationVisible(false): the service runs as a
    // background service until it is shown again.
    private var notificationHidden: Boolean = false

    private lateinit var foregroundServiceStatus: ForegroundServiceStatus
    private lateinit var foregroundServiceTypes: ForegroundServiceTypes
    private lateinit var foregroundTaskOptions: ForegroundTaskOptions
    private lateinit var foregroundTaskData: ForegroundTaskData
    private lateinit var notificationOptions: NotificationOptions
    private lateinit var notificationContent: NotificationContent
    private var prevForegroundTaskOptions: ForegroundTaskOptions? = null
    private var prevForegroundTaskData: ForegroundTaskData? = null
    private var prevNotificationOptions: NotificationOptions? = null
    private var prevNotificationContent: NotificationContent? = null

    // Whether startForeground() has been called for the current start.
    private var isForeground: Boolean = false

    // The types the service is running with right now.
    private var startedTypes: Int = 0

    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null

    private var isTimeout: Boolean = false

    // Why the service stops, for the task's run journal ("appTerminated" when
    // the user removed the app from recent apps with stopWithTask).
    private var stopReason: String? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        isTimeout = false
        stopReason = null
        loadDataFromPreferences()

        val prefs = getSharedPreferences(PrefsKey.FOREGROUND_TASK_OPTIONS_PREFS, Context.MODE_PRIVATE)
        if (prefs.contains(PrefsKey.STOP_WITH_TASK) && prefs.getBoolean(PrefsKey.STOP_WITH_TASK, false)) {
            (application as? Application)?.let {
                TrackVisibilityUtils.install(it) {
                    // The UI was closed: stop like stopService() would, so the
                    // service is neither auto-restarted nor started at boot.
                    ForegroundServiceStatus.setData(this, ForegroundServiceAction.API_STOP)
                    stopForegroundService()
                }
            }
        }

        // The command travels with the intent; the stored one is only used
        // for intents that carry none (system restarts of a sticky service).
        var action = intent?.getStringExtra(ServiceIntents.EXTRA_ACTION) ?: foregroundServiceStatus.action
        val foregroundRequired =
            intent?.getBooleanExtra(ServiceIntents.EXTRA_FOREGROUND_REQUIRED, false) == true
        val isSetStopWithTaskFlag = ForegroundServiceUtils.isSetStopWithTaskFlag(this)
        Log.d(TAG, "onStartCommand action=$action foregroundRequired=$foregroundRequired startId=$startId")
        // The task reads the command to tell TaskStarter.developer from .system.
        foregroundServiceStatus = ForegroundServiceStatus(action)

        if (action == ForegroundServiceAction.API_STOP) {
            // A start sent with startForegroundService() must reach
            // startForeground() even if a stop overtook it.
            if (foregroundRequired) {
                try { startForegroundService() } catch (e: Exception) { Log.e(TAG, e.message, e) }
            }
            stopForegroundService()
            return START_NOT_STICKY
        }

        try {
            if (intent == null) {
                ForegroundServiceStatus.setData(this, ForegroundServiceAction.RESTART)
                foregroundServiceStatus = ForegroundServiceStatus.getData(this)
                action = foregroundServiceStatus.action
            }

            when (action) {
                ForegroundServiceAction.API_START,
                ForegroundServiceAction.API_RESTART -> {
                    startForegroundService()
                    createForegroundTask()
                }
                ForegroundServiceAction.API_UPDATE -> {
                    changeServiceTypesIfRequested()
                    updateNotification()
                    val prevCallbackHandle = prevForegroundTaskData?.callbackHandle
                    val currCallbackHandle = foregroundTaskData.callbackHandle
                    if (prevCallbackHandle != currCallbackHandle) {
                        createForegroundTask()
                    } else {
                        val prevEventAction = prevForegroundTaskOptions?.eventAction
                        val currEventAction = foregroundTaskOptions.eventAction
                        if (prevEventAction != currEventAction) {
                            updateForegroundTask()
                        }
                    }
                }
                ForegroundServiceAction.REBOOT,
                ForegroundServiceAction.RESTART -> {
                    startForegroundService()
                    createForegroundTask()
                    Log.d(TAG, "The service has been restarted by Android OS.")
                }
            }
        } catch (e: Exception) {
            Log.e(TAG, e.message, e)
            stopForegroundService()
        }

        return if (isSetStopWithTaskFlag) {
            START_NOT_STICKY
        } else {
            START_STICKY
        }
    }

    override fun onBind(intent: Intent?): IBinder? {
        return null
    }

    override fun onDestroy() {
        super.onDestroy()
        TrackVisibilityUtils.uninstall()
        Log.d(TAG, "onDestroy")
        val isTimeout = this.isTimeout
        destroyForegroundTask(isTimeout, stopReason)
        stopForegroundService()
        if (instance === this) instance = null

        var isCorrectlyStopped = false
        if (::foregroundServiceStatus.isInitialized) {
            isCorrectlyStopped = foregroundServiceStatus.isCorrectlyStopped()
        }

        // Safely handle auto-restart by checking if options are initialized.
        if (::foregroundTaskOptions.isInitialized) {
            val allowAutoRestart = foregroundTaskOptions.allowAutoRestart
            // A hidden notification ties the service to the app's life (#306):
            // Android stopping it then is expected, not something to undo.
            if (allowAutoRestart && !isCorrectlyStopped && !notificationHidden &&
                !ForegroundServiceUtils.isSetStopWithTaskFlag(this)) {
                Log.e(TAG, "The service will be restarted after 5 seconds because it wasn't properly stopped.")
                RestartReceiver.setRestartAlarm(this, 5000)
            }
        }
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        super.onTaskRemoved(rootIntent)
        if (ForegroundServiceUtils.isSetStopWithTaskFlag(this)) {
            stopReason = "appTerminated"
            stopSelf()
        } else {
            RestartReceiver.setRestartAlarm(this, 1000)
        }
    }

    override fun onTimeout(startId: Int) {
        super.onTimeout(startId)
        // Android 15+ also calls onTimeout(startId, fgsType), handled below.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM) return
        isTimeout = true
        stopForegroundService()
        Log.e(TAG, "The service(id: $startId) timed out and was terminated by the system.")
    }

    /**
     * Android 15 gives dataSync and mediaProcessing 6 hours in 24. When one
     * runs out, the service used to stop even if it also had a type without a
     * limit, such as connectedDevice (upstream issues #350, #345). Now it goes
     * on with its other types, and the task hears about it in
     * onServiceTimeout.
     */
    @RequiresApi(Build.VERSION_CODES.VANILLA_ICE_CREAM)
    override fun onTimeout(startId: Int, fgsType: Int) {
        super.onTimeout(startId, fgsType)
        ForegroundServiceTypes.dartIndexOf(fgsType)?.let { task?.invokeMethod("onServiceTimeout", it) }
        val remaining = ServiceTypePermissions.granted(this, startedTypes and fgsType.inv())
        if (remaining != 0) {
            try {
                startForeground(notificationOptions.serviceId, createNotification(), remaining)
                startedTypes = remaining
                Log.w(TAG, "Service type $fgsType timed out; running on with types $remaining.")
                return
            } catch (e: Exception) {
                Log.w(TAG, "Could not go on without the timed-out type: ${e.message}")
            }
        }
        isTimeout = true
        stopForegroundService()
        Log.e(TAG, "The service(id: $startId) timed out and was terminated by the system.")
    }

    /** updateService(serviceTypes:) switches types without stopping the service. */
    private fun changeServiceTypesIfRequested() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || !isForeground) return
        val requested = ServiceTypePermissions.resolve(this, foregroundServiceTypes.value)
        if (requested == 0 || requested == startedTypes) return
        try {
            startForegroundWithAllowedTypes(notificationOptions.serviceId, createNotification())
            Log.d(TAG, "Service types changed to $startedTypes.")
        } catch (e: Exception) {
            Log.w(TAG, "Could not change the service types; keeping $startedTypes: ${e.message}")
        }
    }

    private fun loadDataFromPreferences() {
        foregroundServiceStatus = ForegroundServiceStatus.getData(applicationContext)
        foregroundServiceTypes = ForegroundServiceTypes.getData(applicationContext)
        if (::foregroundTaskOptions.isInitialized) { prevForegroundTaskOptions = foregroundTaskOptions }
        foregroundTaskOptions = ForegroundTaskOptions.getData(applicationContext)
        if (::foregroundTaskData.isInitialized) { prevForegroundTaskData = foregroundTaskData }
        foregroundTaskData = ForegroundTaskData.getData(applicationContext)
        if (::notificationOptions.isInitialized) { prevNotificationOptions = notificationOptions }
        notificationOptions = NotificationOptions.getData(applicationContext)
        if (::notificationContent.isInitialized) { prevNotificationContent = notificationContent }
        notificationContent = NotificationContent.getData(applicationContext)
    }

    @SuppressLint("WrongConstant", "SuspiciousIndentation")
    private fun startForegroundService() {
        RestartReceiver.cancelRestartAlarm(this)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            createNotificationChannel()
        }

        val serviceId = notificationOptions.serviceId
        val notification = createNotification()
        startForegroundWithAllowedTypes(serviceId, notification)
        isForeground = true
        notificationHidden = false

        releaseLockMode()
        acquireLockMode()

        _isRunningServiceState.update { true }
    }

    /**
     * Starts in the foreground with the requested types whose permissions are
     * in place. If Android still refuses the combination, the types are tried
     * one by one, so one bad type does not take the whole service down.
     */
    @SuppressLint("WrongConstant")
    private fun startForegroundWithAllowedTypes(serviceId: Int, notification: Notification) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            startForeground(serviceId, notification)
            return
        }
        val requested = ServiceTypePermissions.resolve(this, foregroundServiceTypes.value)
        if (requested == 0) {
            startForeground(serviceId, notification, foregroundServiceTypes.value)
            startedTypes = 0
            return
        }
        val allowed = ServiceTypePermissions.granted(this, requested)
        if (allowed != requested) {
            Log.w(TAG, "Starting without the service types whose permissions are missing " +
                "(requested $requested, allowed $allowed).")
        }
        try {
            val types = if (allowed != 0) allowed else requested
            startForeground(serviceId, notification, types)
            startedTypes = types
            return
        } catch (e: Exception) {
            Log.w(TAG, "startForeground with types $allowed failed: ${e.message}")
        }
        var started = 0
        var lastError: Exception? = null
        for (bit in ServiceTypePermissions.bits(requested)) {
            try {
                startForeground(serviceId, notification, started or bit)
                started = started or bit
            } catch (e: Exception) {
                lastError = e
            }
        }
        if (started == 0) throw lastError ?: IllegalStateException("No service type could be started.")
        startedTypes = started
    }

    private fun stopForegroundService() {
        RestartReceiver.cancelRestartAlarm(this)
        isForeground = false

        releaseLockMode()
        stopForeground(true)
        stopSelf()

        _isRunningServiceState.update { false }
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun createNotificationChannel() {
        val channelId = notificationOptions.channelId
        val channelName = notificationOptions.channelName
        val channelDesc = notificationOptions.channelDescription
        var channelImportance = notificationOptions.channelImportance
        // A channel below IMPORTANCE_DEFAULT never makes a sound, and the
        // default is LOW, so playSound: true did nothing (upstream #329).
        if (notificationOptions.playSound && channelImportance < NotificationManager.IMPORTANCE_DEFAULT) {
            channelImportance = NotificationManager.IMPORTANCE_DEFAULT
        }

        val nm = getSystemService(NotificationManager::class.java)
        val existing = nm.getNotificationChannel(channelId)
        if (existing != null && notificationOptions.playSound &&
            (existing.importance < NotificationManager.IMPORTANCE_DEFAULT || existing.sound == null)) {
            Log.w(TAG, "Channel '$channelId' was created without sound, and Android does not let " +
                "an app change that. Use a new channelId for playSound to take effect.")
        }
        if (existing == null) {
            val channel = NotificationChannel(channelId, channelName, channelImportance).apply {
                if (channelDesc != null) {
                    description = channelDesc
                }
                enableVibration(notificationOptions.enableVibration)
                if (!notificationOptions.playSound) {
                    setSound(null, null)
                }
                setShowBadge(notificationOptions.showBadge)
            }
            nm.createNotificationChannel(channel)
        }
    }

    private fun createNotification(): Notification {
        // notification icon
        val icon = notificationContent.icon
        val iconResId = getIconResId(icon)
        val iconBackgroundColor = icon?.backgroundColorRgb?.let(::getRgbColor)

        // notification intent
        val contentIntent = getContentIntent()
        val deleteIntent = getDeleteIntent()

        val currButtons = notificationContent.buttons
        val progress = notificationContent.progress?.takeIf { it.isShown }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val builder = Notification.Builder(this, notificationOptions.channelId)
            builder.setOngoing(true)
            builder.setShowWhen(notificationOptions.showWhen)
            builder.setSmallIcon(iconResId)
            builder.setContentIntent(contentIntent)
            builder.setContentTitle(notificationContent.title)
            builder.setContentText(notificationContent.text)
            builder.style = Notification.BigTextStyle()
            builder.setVisibility(notificationOptions.visibility)
            builder.setOnlyAlertOnce(notificationOptions.onlyAlertOnce)
            if (iconBackgroundColor != null) {
                builder.setColor(iconBackgroundColor)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                builder.setDeleteIntent(deleteIntent)
            }

            if (progress != null) {
                builder.setProgress(progress.max, progress.progress, progress.indeterminate)
                // Android 16: the progress-centric style (a wider bar, shown
                // in the status bar chip and on the lock screen).
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA) {
                    builder.style = createProgressStyle(progress)
                }
            }

            val actions = buildNotificationActions(currButtons)
            for (action in actions) {
                builder.addAction(action)
            }

            return builder.build().also { lastNotification = it }
        } else {
            val builder = NotificationCompat.Builder(this, notificationOptions.channelId)
            builder.setOngoing(true)
            builder.setShowWhen(notificationOptions.showWhen)
            builder.setSmallIcon(iconResId)
            builder.setContentIntent(contentIntent)
            builder.setContentTitle(notificationContent.title)
            builder.setContentText(notificationContent.text)
            builder.setStyle(NotificationCompat.BigTextStyle().bigText(notificationContent.text))
            builder.setVisibility(notificationOptions.visibility)
            builder.setOnlyAlertOnce(notificationOptions.onlyAlertOnce)
            if (iconBackgroundColor != null) {
                builder.color = iconBackgroundColor
            }
            if (!notificationOptions.enableVibration) {
                builder.setVibrate(longArrayOf(0L))
            }
            if (!notificationOptions.playSound) {
                builder.setSound(null)
            } else {
                builder.setDefaults(NotificationCompat.DEFAULT_SOUND)
            }
            builder.priority = notificationOptions.priority
            if (progress != null) {
                builder.setProgress(progress.max, progress.progress, progress.indeterminate)
            }

            val actions = buildNotificationCompatActions(currButtons)
            for (action in actions) {
                builder.addAction(action)
            }

            return builder.build().also { lastNotification = it }
        }
    }

    private fun updateNotification() {
        // Hidden with setAndroidNotificationVisible(false): posting it would
        // show a notification while the service is not in the foreground.
        if (notificationHidden) {
            createNotification()
            return
        }
        val serviceId = notificationOptions.serviceId
        val notification = createNotification()
        val nm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            getSystemService(NotificationManager::class.java)
        } else {
            // crash 23+
            ContextCompat.getSystemService(this, NotificationManager::class.java)
        }
        nm?.notify(serviceId, notification)
    }

    @SuppressLint("WakelockTimeout")
    private fun acquireLockMode() {
        if (foregroundTaskOptions.allowWakeLock && (wakeLock == null || wakeLock?.isHeld == false)) {
            wakeLock =
                (applicationContext.getSystemService(Context.POWER_SERVICE) as PowerManager).run {
                    newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "ForegroundService:WakeLock").apply {
                        setReferenceCounted(false)
                        acquire()
                    }
                }
        }

        if (foregroundTaskOptions.allowWifiLock && (wifiLock == null || wifiLock?.isHeld == false)) {
            wifiLock =
                (applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager).run {
                    createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "ForegroundService:WifiLock").apply {
                        setReferenceCounted(false)
                        acquire()
                    }
                }
        }
    }

    private fun releaseLockMode() {
        wakeLock?.let {
            if (it.isHeld) {
                it.release()
                wakeLock = null
            }
        }

        wifiLock?.let {
            if (it.isHeld) {
                it.release()
                wifiLock = null
            }
        }
    }

    private var startTimeouts = 0

    /**
     * A notification with no task behind it helps nobody, so the service
     * stops (and is not restarted) instead of staying a "zombie" (upstream
     * issues #340, #366).
     */
    private fun stopWithoutTask() {
        ForegroundServiceStatus.setData(this, ForegroundServiceAction.API_STOP)
        stopForegroundService()
    }

    private fun createForegroundTask(resetStartTimeouts: Boolean = true) {
        destroyForegroundTask()
        if (resetStartTimeouts) startTimeouts = 0

        task = ForegroundTask(
            context = this,
            serviceStatus = foregroundServiceStatus,
            taskData = foregroundTaskData,
            taskEventAction = foregroundTaskOptions.eventAction,
            taskLifecycleListener = taskLifecycleListeners,
            onStartTimeout = {
                // Try a fresh engine a few times before giving up.
                startTimeouts++
                if (startTimeouts <= 3) {
                    Log.w(TAG, "Recreating the task (attempt $startTimeouts of 3).")
                    createForegroundTask(resetStartTimeouts = false)
                } else {
                    Log.e(TAG, "The task did not start after 3 attempts; stopping the service.")
                    stopWithoutTask()
                }
            },
            onCallbackMissing = { stopWithoutTask() }
        )
    }

    private fun updateForegroundTask() {
        task?.update(taskEventAction = foregroundTaskOptions.eventAction)
    }

    private fun destroyForegroundTask(isTimeout: Boolean = false, reason: String? = null) {
        task?.destroy(isTimeout, reason)
        task = null
    }

    private fun getIconResId(icon: NotificationIcon?): Int {
        try {
            val packageManager = applicationContext.packageManager
            val packageName = applicationContext.packageName
            val appInfo = packageManager.getApplicationInfo(packageName, PackageManager.GET_META_DATA)

            // application icon
            if (icon == null) {
                return appInfo.icon
            }

            // custom icon
            val metaData = appInfo.metaData
            if (metaData != null) {
                return metaData.getInt(icon.metaDataName)
            }

            return 0
        } catch (e: Exception) {
            Log.e(TAG, "getIconResId($icon)", e)
            return 0
        }
    }

    private fun getContentIntent(): PendingIntent {
        val packageManager = applicationContext.packageManager
        val packageName = applicationContext.packageName
        val intent = packageManager.getLaunchIntentForPackage(packageName)?.apply {
            putExtra(INTENT_DATA_NAME, ACTION_NOTIFICATION_PRESSED)

            // set initialRoute
            val initialRoute = notificationContent.initialRoute
            if (initialRoute != null) {
                putExtra("route", initialRoute)
            }
        }

        var flags = PendingIntent.FLAG_UPDATE_CURRENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            flags = flags or PendingIntent.FLAG_IMMUTABLE
        }

        return PendingIntent.getActivity(this, RequestCode.NOTIFICATION_PRESSED, intent, flags)
    }

    @RequiresApi(Build.VERSION_CODES.BAKLAVA)
    private fun createProgressStyle(progress: NotificationProgress): Notification.ProgressStyle {
        val style = Notification.ProgressStyle()
        if (progress.indeterminate) {
            style.setProgressIndeterminate(true)
        } else {
            style.setProgressSegments(listOf(Notification.ProgressStyle.Segment(progress.max)))
            style.setProgress(progress.progress.coerceIn(0, progress.max))
        }
        return style
    }

    /** An explicit intent to [NotificationActionReceiver]. */
    private fun actionIntent(action: String, data: String?): Intent =
        Intent(this, NotificationActionReceiver::class.java).apply {
            this.action = action
            if (data != null) putExtra(NotificationActionReceiver.EXTRA_DATA, data)
        }

    // FLAG_UPDATE_CURRENT: the PendingIntent always carries the current
    // button's id, even when a button at the same position changed.
    private fun buttonPendingIntent(index: Int, id: String): PendingIntent =
        PendingIntent.getBroadcast(
            this,
            RequestCode.NOTIFICATION_BUTTON_BASE + index,
            actionIntent(ACTION_NOTIFICATION_BUTTON_PRESSED, id),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

    private fun setNotificationVisibleInternal(visible: Boolean): Boolean {
        if (!isRunningServiceState.value) return false
        if (!visible) {
            if (isForeground) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    stopForeground(STOP_FOREGROUND_REMOVE)
                } else {
                    @Suppress("DEPRECATION")
                    stopForeground(true)
                }
                isForeground = false
            }
            notificationHidden = true
            return true
        }
        if (isForeground) return true
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                createNotificationChannel()
            }
            startForegroundWithAllowedTypes(notificationOptions.serviceId, createNotification())
            isForeground = true
            notificationHidden = false
            true
        } catch (e: Exception) {
            // ForegroundServiceStartNotAllowedException: the app is not on screen.
            Log.w(TAG, "Could not show the notification again: ${e.message}")
            false
        }
    }

    private fun getDeleteIntent(): PendingIntent {
        val intent = actionIntent(ACTION_NOTIFICATION_DISMISSED, null)

        var flags = PendingIntent.FLAG_UPDATE_CURRENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            flags = flags or PendingIntent.FLAG_IMMUTABLE
        }

        return PendingIntent.getBroadcast(this, RequestCode.NOTIFICATION_DISMISSED, intent, flags)
    }

    private fun getRgbColor(rgb: String): Int? {
        val rgbSet = rgb.split(",")
        return if (rgbSet.size == 3) {
            Color.rgb(rgbSet[0].toInt(), rgbSet[1].toInt(), rgbSet[2].toInt())
        } else {
            null
        }
    }

    private fun getTextSpan(text: String, color: Int?): Spannable {
        return if (color != null) {
            SpannableString(text).apply {
                setSpan(ForegroundColorSpan(color), 0, length, 0)
            }
        } else {
            SpannableString(text)
        }
    }

    private fun buildNotificationActions(
        buttons: List<NotificationButton>
    ): List<Notification.Action> {
        val actions = mutableListOf<Notification.Action>()
        for (i in buttons.indices) {
            val textColor = buttons[i].textColorRgb?.let(::getRgbColor)
            val text = getTextSpan(buttons[i].text, textColor)
            val pendingIntent = buttonPendingIntent(i, buttons[i].id)
            val action = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                Notification.Action.Builder(null, text, pendingIntent).build()
            } else {
                Notification.Action.Builder(0, text, pendingIntent).build()
            }
            actions.add(action)
        }

        return actions
    }

    private fun buildNotificationCompatActions(
        buttons: List<NotificationButton>
    ): List<NotificationCompat.Action> {
        val actions = mutableListOf<NotificationCompat.Action>()
        for (i in buttons.indices) {
            val textColor = buttons[i].textColorRgb?.let(::getRgbColor)
            val text = getTextSpan(buttons[i].text, textColor)
            val pendingIntent = buttonPendingIntent(i, buttons[i].id)
            val action = NotificationCompat.Action.Builder(0, text, pendingIntent).build()
            actions.add(action)
        }

        return actions
    }
}