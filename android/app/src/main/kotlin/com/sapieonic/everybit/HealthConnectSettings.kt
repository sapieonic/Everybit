package com.sapieonic.everybit

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Opens the place where you choose what Everybit may read, for lib/platform/health_source.dart. */
class HealthConnectSettings(private val activity: Activity) {
    fun listen(messenger: BinaryMessenger) {
        MethodChannel(messenger, "everybit/health_connect").setMethodCallHandler { call, result ->
            if (call.method == "openSettings") result.success(open()) else result.notImplemented()
        }
    }

    /** The first of the screens that this phone has. */
    private fun open(): Boolean = screens().any { intent ->
        try {
            activity.startActivity(intent)
            true
        } catch (e: ActivityNotFoundException) {
            false
        } catch (e: SecurityException) {
            false
        }
    }

    private fun screens(): List<Intent> =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            listOf(
                // Everybit's own page in Health Connect, then its front page.
                Intent("android.health.connect.action.MANAGE_HEALTH_PERMISSIONS")
                    .putExtra(Intent.EXTRA_PACKAGE_NAME, activity.packageName),
                Intent("android.health.connect.action.HEALTH_HOME_SETTINGS"),
            )
        } else {
            listOf(Intent("androidx.health.ACTION_HEALTH_CONNECT_SETTINGS"))
        }
}
