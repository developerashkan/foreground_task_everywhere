package io.github.developerashkan.foreground_task_everywhere.utils

import android.Manifest
import android.app.role.RoleManager
import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import io.github.developerashkan.foreground_task_everywhere.service.ForegroundService

/**
 * Which foreground service types the app may start right now.
 *
 * Since Android 14 a type is only allowed when its FOREGROUND_SERVICE_*
 * permission is declared and, for some types, a runtime permission is
 * granted. flutter_foreground_task 11.0.3 always started with every type,
 * so one missing or revoked permission threw a SecurityException and, because
 * startForeground() was then never called, crashed the app with
 * ForegroundServiceDidNotStartInTimeException (upstream issues #320, #354).
 */
object ServiceTypePermissions {
    /** The types of the service as declared in the manifest. */
    fun manifestTypes(context: Context): Int {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return 0
        return try {
            val info = context.packageManager.getServiceInfo(
                ComponentName(context, ForegroundService::class.java), 0)
            info.foregroundServiceType
        } catch (e: Exception) {
            0
        }
    }

    /** Resolves FOREGROUND_SERVICE_TYPE_MANIFEST to the declared types. */
    fun resolve(context: Context, types: Int): Int {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return types
        return if (types == ServiceInfo.FOREGROUND_SERVICE_TYPE_MANIFEST) manifestTypes(context) else types
    }

    /** The types of [types] whose permissions are in place. */
    fun granted(context: Context, types: Int): Int {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) return types
        var result = 0
        for (bit in bits(types)) {
            if (isAllowed(context, bit)) result = result or bit
        }
        return result
    }

    /**
     * Types an app targeting Android 15 may not start from BOOT_COMPLETED.
     * https://developer.android.com/about/versions/15/behavior-changes-15#fgs-boot-completed
     */
    fun bootAllowed(types: Int): Int {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return types
        var restricted = ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC or
            ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK or
            ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL or
            ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            restricted = restricted or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA or
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
        }
        return types and restricted.inv()
    }

    fun bits(types: Int): List<Int> {
        val result = mutableListOf<Int>()
        var rest = types
        while (rest != 0) {
            val bit = Integer.lowestOneBit(rest)
            result.add(bit)
            rest = rest and bit.inv()
        }
        return result
    }

    private fun has(context: Context, permission: String): Boolean =
        context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    private fun hasAny(context: Context, permissions: List<String>): Boolean =
        permissions.any { has(context, it) }

    private fun isAllowed(context: Context, type: Int): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) return true
        return when (type) {
            ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA ->
                has(context, Manifest.permission.FOREGROUND_SERVICE_CAMERA) &&
                    has(context, Manifest.permission.CAMERA)
            ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE ->
                // USB access granted through UsbManager cannot be checked here,
                // so with none of these the type is kept and Android decides.
                has(context, Manifest.permission.FOREGROUND_SERVICE_CONNECTED_DEVICE)
            ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC ->
                has(context, Manifest.permission.FOREGROUND_SERVICE_DATA_SYNC)
            ServiceInfo.FOREGROUND_SERVICE_TYPE_HEALTH ->
                has(context, Manifest.permission.FOREGROUND_SERVICE_HEALTH) &&
                    (hasAny(context, listOf(
                        Manifest.permission.ACTIVITY_RECOGNITION,
                        Manifest.permission.BODY_SENSORS,
                        Manifest.permission.HIGH_SAMPLING_RATE_SENSORS,
                    )) || hasHealthPermission(context))
            ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION ->
                has(context, Manifest.permission.FOREGROUND_SERVICE_LOCATION) &&
                    hasAny(context, listOf(
                        Manifest.permission.ACCESS_COARSE_LOCATION,
                        Manifest.permission.ACCESS_FINE_LOCATION,
                    ))
            ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK ->
                has(context, Manifest.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK)
            ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION ->
                has(context, Manifest.permission.FOREGROUND_SERVICE_MEDIA_PROJECTION)
            ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE ->
                has(context, Manifest.permission.FOREGROUND_SERVICE_MICROPHONE) &&
                    has(context, Manifest.permission.RECORD_AUDIO)
            ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL ->
                has(context, Manifest.permission.FOREGROUND_SERVICE_PHONE_CALL) &&
                    (has(context, Manifest.permission.MANAGE_OWN_CALLS) || isDialer(context))
            ServiceInfo.FOREGROUND_SERVICE_TYPE_REMOTE_MESSAGING ->
                has(context, Manifest.permission.FOREGROUND_SERVICE_REMOTE_MESSAGING)
            ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE ->
                has(context, Manifest.permission.FOREGROUND_SERVICE_SPECIAL_USE)
            ServiceInfo.FOREGROUND_SERVICE_TYPE_SYSTEM_EXEMPTED ->
                has(context, Manifest.permission.FOREGROUND_SERVICE_SYSTEM_EXEMPTED)
            else -> true
        }
    }

    // Android 16 replaces BODY_SENSORS with android.permission.health.*.
    private fun hasHealthPermission(context: Context): Boolean {
        return try {
            val info = context.packageManager.getPackageInfo(
                context.packageName, PackageManager.GET_PERMISSIONS)
            val requested = info.requestedPermissions ?: return false
            requested.any { it.startsWith("android.permission.health.") && has(context, it) }
        } catch (e: Exception) {
            false
        }
    }

    private fun isDialer(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return false
        val rm = context.getSystemService(RoleManager::class.java) ?: return false
        return rm.isRoleAvailable(RoleManager.ROLE_DIALER) && rm.isRoleHeld(RoleManager.ROLE_DIALER)
    }
}
