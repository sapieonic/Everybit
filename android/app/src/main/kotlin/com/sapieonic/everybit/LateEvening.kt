package com.sapieonic.everybit

import android.content.Intent
import android.util.Log
import org.json.JSONObject
import java.time.Duration
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId

/**
 * Makes an evening reminder that comes late still leave when its day is over.
 *
 * The notification plugin keeps every reminder on the screen for a fixed time,
 * counted from when it comes. Android can deliver one hours late, above all when
 * the phone was off. Then it would stay for hours into the next day. One that
 * comes only after its day makes no sound and is gone at once.
 *
 * Changes only what the plugin is about to show. If anything here fails, the
 * reminder comes as it was set. The plugin also keeps these two values for the
 * next time, so both are always written anew.
 *
 * "stays" and "evening" come from writeEvening in evening_reminders.dart. After
 * updating the plugin, check that NotificationDetails.java has the same names.
 */
object LateEvening {
    private const val DETAILS = "notificationDetails"
    private const val CHANNEL = "evening"

    fun fit(intent: Intent, now: Instant = Instant.now()) {
        try {
            val details = JSONObject(intent.getStringExtra(DETAILS) ?: return)
            if (details.optString("channelId") != CHANNEL) return
            val stays = JSONObject(details.getString("payload")).getLong("stays")
            val end = LocalDateTime.parse(details.getString("scheduledDateTime"))
                .plusMinutes(stays)
                .atZone(ZoneId.of(details.getString("timeZoneName")))
                .toInstant()
            val left = Duration.between(now, end).toMillis()
            details.put("timeoutAfter", maxOf(left, 1L))
            details.put("silent", left <= 0)
            intent.putExtra(DETAILS, details.toString())
        } catch (e: Exception) {
            Log.w("Everybit", "Can't tell if a reminder is late: ${e.javaClass.simpleName}")
        }
    }
}
