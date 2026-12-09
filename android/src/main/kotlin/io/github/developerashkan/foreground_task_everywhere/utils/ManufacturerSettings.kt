package io.github.developerashkan.foreground_task_everywhere.utils

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.util.Log

/**
 * Manufacturer screens where the user lets an app start by itself and run in
 * the background ("Autostart", "Protected apps", "Sleeping apps"...).
 *
 * Xiaomi, Huawei, Oppo, Vivo, Samsung and others kill background apps beyond
 * what Android does, foreground services included, unless the user allows the
 * app on one of these screens (upstream issues #343, #315; dontkillmyapp.com).
 * The list follows dontkillmyapp.com and the screens' published names.
 */
object ManufacturerSettings {
    private val SCREENS = listOf(
        // Xiaomi, Redmi, POCO (MIUI / HyperOS)
        "com.miui.securitycenter" to "com.miui.permcenter.autostart.AutoStartManagementActivity",
        // Huawei (EMUI) and Honor (MagicOS)
        "com.huawei.systemmanager" to "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
        "com.huawei.systemmanager" to "com.huawei.systemmanager.optimize.process.ProtectActivity",
        "com.huawei.systemmanager" to "com.huawei.systemmanager.appcontrol.activity.StartupAppControlActivity",
        "com.hihonor.systemmanager" to "com.hihonor.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
        // Oppo, Realme, OnePlus (ColorOS / OxygenOS)
        "com.coloros.safecenter" to "com.coloros.safecenter.permission.startup.StartupAppListActivity",
        "com.coloros.safecenter" to "com.coloros.safecenter.startupapp.StartupAppListActivity",
        "com.oppo.safe" to "com.oppo.safe.permission.startup.StartupAppListActivity",
        "com.oneplus.security" to "com.oneplus.security.chainlaunch.view.ChainLaunchAppListActivity",
        // Vivo, iQOO (Funtouch / OriginOS)
        "com.vivo.permissionmanager" to "com.vivo.permissionmanager.activity.BgStartUpManagerActivity",
        "com.iqoo.secure" to "com.iqoo.secure.ui.phoneoptimize.BgStartUpManager",
        "com.iqoo.secure" to "com.iqoo.secure.ui.phoneoptimize.AddWhiteListActivity",
        // Samsung (One UI): battery, with "Sleeping apps" / "Never sleeping apps"
        "com.samsung.android.lool" to "com.samsung.android.sm.battery.ui.BatteryActivity",
        "com.samsung.android.sm" to "com.samsung.android.sm.battery.ui.BatteryActivity",
        // Asus, Nokia (HMD), Letv
        "com.asus.mobilemanager" to "com.asus.mobilemanager.autostart.AutoStartActivity",
        "com.asus.mobilemanager" to "com.asus.mobilemanager.entry.FunctionActivity",
        "com.evenwell.powersaving.g3" to "com.evenwell.powersaving.g3.exception.PowerSaverExceptionActivity",
        "com.letv.android.letvsafe" to "com.letv.android.letvsafe.AutobootManageActivity",
    )

    private fun intents(): List<Intent> = SCREENS.map { (pkg, cls) ->
        Intent().setComponent(ComponentName(pkg, cls))
    }

    private fun find(context: Context): Intent? = intents().firstOrNull {
        val info = context.packageManager.resolveActivity(it, PackageManager.MATCH_DEFAULT_ONLY)
        info?.activityInfo?.exported == true
    }

    /** Whether this phone has one of the screens. */
    fun isAvailable(context: Context): Boolean = find(context) != null

    /** Opens the screen; false if this phone has none or it would not open. */
    fun open(context: Context, activity: Activity?): Boolean {
        val intent = find(context) ?: return false
        return try {
            if (activity != null) {
                activity.startActivity(intent)
            } else {
                context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }
            true
        } catch (e: Exception) {
            Log.w("ManufacturerSettings", "Could not open ${intent.component}: ${e.message}")
            false
        }
    }
}
