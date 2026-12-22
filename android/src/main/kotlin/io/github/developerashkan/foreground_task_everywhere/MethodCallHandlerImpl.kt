package io.github.developerashkan.foreground_task_everywhere

import android.app.Activity
import android.content.Context
import android.content.Intent

import io.github.developerashkan.foreground_task_everywhere.errors.ActivityNotAttachedException
import io.github.developerashkan.foreground_task_everywhere.models.NotificationPermission
import io.github.developerashkan.foreground_task_everywhere.service.ForegroundService
import io.github.developerashkan.foreground_task_everywhere.service.NotificationPermissionCallback
import io.github.developerashkan.foreground_task_everywhere.service.ServiceProvider
import io.github.developerashkan.foreground_task_everywhere.utils.ErrorHandleUtils
import io.github.developerashkan.foreground_task_everywhere.utils.ManifestCheck
import io.github.developerashkan.foreground_task_everywhere.utils.PluginUtils
import io.github.developerashkan.foreground_task_everywhere.utils.ManufacturerSettings

import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.util.UUID
import kotlin.Exception

/** MethodCallHandlerImpl */
class MethodCallHandlerImpl(private val context: Context, private val provider: ServiceProvider) :
    MethodChannel.MethodCallHandler,
    FlutterForegroundTaskPluginChannel,
    PluginRegistry.ActivityResultListener {
    private lateinit var channel: MethodChannel

    private var activity: Activity? = null
    private var methodCodes: MutableMap<Int, Int> = mutableMapOf()
    private var methodResults: MutableMap<Int, MethodChannel.Result> = mutableMapOf()

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments
        try {
            when (call.method) {
                "checkNotificationPermission" -> {
                    checkActivityNull().let {
                        val status = provider.getNotificationPermissionManager().checkPermission(it)
                        result.success(status.ordinal)
                    }
                }

                "requestNotificationPermission" -> {
                    checkActivityNull().let {
                        val callback = object : NotificationPermissionCallback {
                            override fun onResult(permissionStatus: NotificationPermission) {
                                result.success(permissionStatus.ordinal)
                            }

                            override fun onError(exception: Exception) {
                                ErrorHandleUtils.handleMethodCallError(result, exception)
                            }
                        }
                        provider.getNotificationPermissionManager().requestPermission(it, callback)
                    }
                }

                "startService" -> {
                    provider.getForegroundServiceManager().start(context, args)
                    result.success(true)
                }

                "restartService" -> {
                    provider.getForegroundServiceManager().restart(context)
                    result.success(true)
                }

                "updateService" -> {
                    provider.getForegroundServiceManager().update(context, args)
                    result.success(true)
                }

                "stopService" -> {
                    provider.getForegroundServiceManager().stop(context)
                    result.success(true)
                }

                // Every branch answers: a call left without an answer keeps
                // its Future (and what it holds) forever (upstream #401).
                "sendData" -> {
                    provider.getForegroundServiceManager().sendData(args)
                    result.success(null)
                }

                "isRunningService" ->
                    result.success(provider.getForegroundServiceManager().isRunningService())

                "attachedActivity" -> result.success(activity != null)

                "minimizeApp" -> {
                    checkActivityNull().let {
                        PluginUtils.minimizeApp(it)
                    }
                    result.success(null)
                }

                "launchApp" ->
                    result.success(PluginUtils.launchApp(context, args as? String))

                "isAppOnForeground" -> result.success(PluginUtils.isAppOnForeground(context))

                "setOnLockScreenVisibility" -> {
                    checkActivityNull().let {
                        if (args is Boolean) {
                            PluginUtils.setOnLockScreenVisibility(it, args)
                        }
                    }
                    result.success(null)
                }

                "wakeUpScreen" -> {
                    PluginUtils.wakeUpScreen(context)
                    result.success(null)
                }

                "isManufacturerBackgroundSettingsAvailable" ->
                    result.success(ManufacturerSettings.isAvailable(context))

                "openManufacturerBackgroundSettings" ->
                    result.success(ManufacturerSettings.open(context, activity))

                "setNotificationVisible" ->
                    result.success(ForegroundService.setNotificationVisible(args as? Boolean ?: true))

                "isNotificationVisible" ->
                    result.success(ForegroundService.isNotificationVisible)

                "debugManifestProblems" ->
                    result.success(ManifestCheck.problems(context))

                "debugNotificationInfo" ->
                    result.success(ForegroundService.debugNotificationInfo(context))

                "debugPressNotificationButton" ->
                    result.success(ForegroundService.debugPressNotificationButton(args as? String ?: ""))

                "isIgnoringBatteryOptimizations" ->
                    result.success(PluginUtils.isIgnoringBatteryOptimizations(context))

                "openIgnoreBatteryOptimizationSettings" -> {
                    checkActivityNull().let {
                        val requestCode = UUID.randomUUID().hashCode() and 0xFFFF
                        methodCodes[requestCode] = RequestCode.OPEN_IGNORE_BATTERY_OPTIMIZATION_SETTINGS
                        methodResults[requestCode] = result
                        PluginUtils.openIgnoreBatteryOptimizationSettings(it, requestCode)
                    }
                }

                "requestIgnoreBatteryOptimization" -> {
                    checkActivityNull().let {
                        val requestCode = UUID.randomUUID().hashCode() and 0xFFFF
                        methodCodes[requestCode] = RequestCode.REQUEST_IGNORE_BATTERY_OPTIMIZATION
                        methodResults[requestCode] = result
                        PluginUtils.requestIgnoreBatteryOptimization(it, requestCode)
                    }
                }

                "canDrawOverlays" -> result.success(PluginUtils.canDrawOverlays(context))

                "openSystemAlertWindowSettings" -> {
                    checkActivityNull().let {
                        val requestCode = UUID.randomUUID().hashCode() and 0xFFFF
                        methodCodes[requestCode] = RequestCode.OPEN_SYSTEM_ALERT_WINDOW_SETTINGS
                        methodResults[requestCode] = result
                        PluginUtils.openSystemAlertWindowSettings(it, requestCode)
                    }
                }

                "canScheduleExactAlarms" ->
                    result.success(PluginUtils.canScheduleExactAlarms(context))

                "openAlarmsAndRemindersSettings" -> {
                    checkActivityNull().let {
                        val requestCode = UUID.randomUUID().hashCode() and 0xFFFF
                        methodCodes[requestCode] = RequestCode.OPEN_ALARMS_AND_REMINDER_SETTINGS
                        methodResults[requestCode] = result
                        PluginUtils.openAlarmsAndRemindersSettings(it, requestCode)
                    }
                }

                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            ErrorHandleUtils.handleMethodCallError(result, e)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        val methodCode = methodCodes[requestCode]
        val methodResult = methodResults[requestCode]
        methodCodes.remove(requestCode)
        methodResults.remove(requestCode)

        if (methodCode == null || methodResult == null) {
            return true
        }

        when (methodCode) {
            RequestCode.OPEN_IGNORE_BATTERY_OPTIMIZATION_SETTINGS ->
                methodResult.success(PluginUtils.isIgnoringBatteryOptimizations(context))
            RequestCode.REQUEST_IGNORE_BATTERY_OPTIMIZATION ->
                methodResult.success(PluginUtils.isIgnoringBatteryOptimizations(context))
            RequestCode.OPEN_SYSTEM_ALERT_WINDOW_SETTINGS ->
                methodResult.success(PluginUtils.canDrawOverlays(context))
            RequestCode.OPEN_ALARMS_AND_REMINDER_SETTINGS ->
                methodResult.success(PluginUtils.canScheduleExactAlarms(context))
        }
        return true
    }

    override fun init(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "foreground_task_everywhere/methods")
        channel.setMethodCallHandler(this)
    }

    override fun setActivity(activity: Activity?) {
        this.activity = activity
    }

    override fun dispose() {
        if (::channel.isInitialized) {
            channel.setMethodCallHandler(null)
        }
    }

    private fun checkActivityNull(): Activity {
        if (activity == null) {
            throw ActivityNotAttachedException()
        }
        return activity!!
    }
}
