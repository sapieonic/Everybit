package com.sapieonic.everybit

import android.content.Context
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray

/**
 * Tells the app when each reminder comes next, as the clock will show it.
 *
 * The notification plugin saves this for its own use, and moves it on only
 * after showing the reminder. So a time in the past means that it never came:
 * the phone was off, or the clock jumped over it. Nothing else on the phone
 * keeps that, and without it a dose could pass without a word.
 *
 * After updating the plugin, check that loadScheduledNotifications in its
 * FlutterLocalNotificationsPlugin.java still reads the same names.
 */
object ReminderAlarms {
    const val CHANNEL = "com.sapieonic.everybit/reminders"
    private const val SAVED = "scheduled_notifications"

    fun listen(context: Context, messenger: BinaryMessenger, onDone: () -> Unit = {}) {
        val app = context.applicationContext
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "setFor" -> result.success(setFor(app))
                "done" -> {
                    result.success(null)
                    onDone()
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun setFor(app: Context): Map<Int, String> = try {
        val json = app.getSharedPreferences(SAVED, Context.MODE_PRIVATE)
            .getString(SAVED, null) ?: "[]"
        val all = JSONArray(json)
        (0 until all.length()).map(all::getJSONObject)
            .filter { it.has("scheduledDateTime") }
            .associate { it.getInt("id") to it.getString("scheduledDateTime") }
    } catch (e: Exception) {
        // Reminders still work without it. Only a missed one stays missed.
        Log.w("Everybit", "Can't tell when reminders come next: ${e.javaClass.simpleName}")
        emptyMap()
    }
}
