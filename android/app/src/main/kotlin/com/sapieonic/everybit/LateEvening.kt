package com.sapieonic.everybit

import android.content.Intent
import android.util.Log
import org.json.JSONObject
import java.time.Duration
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.temporal.ChronoUnit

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
 * "stays" comes from writeEvening in evening_reminders.dart, and the channel's
 * name from the same file. After updating the plugin, check that
 * NotificationDetails.java has the same names.
 */
object LateEvening {
    private const val DETAILS = "notificationDetails"
    private const val CHANNEL = "evening"

    fun fit(intent: Intent, now: Instant = Instant.now()) {
        try {
            val details = JSONObject(intent.getStringExtra(DETAILS) ?: return)
            if (details.optString("channelId") != CHANNEL) return
            val stays = JSONObject(details.getString("payload")).getLong("stays")
            val zone = ZoneId.of(details.getString("timeZoneName"))
            var due = LocalDateTime.parse(details.getString("scheduledDateTime"))
            // After weeks with the phone off, a weekly one still has its first
            // date, and may be about today all the same.
            if (!details.isNull("matchDateTimeComponents")) {
                val weeks = ChronoUnit.WEEKS.between(due, LocalDateTime.ofInstant(now, zone))
                due = due.plusWeeks(maxOf(weeks, 0L))
            }
            val end = due.plusMinutes(stays).atZone(zone).toInstant()
            val left = Duration.between(now, end).toMillis()
            details.put("timeoutAfter", maxOf(left, 1L))
            details.put("silent", left <= 0)
            intent.putExtra(DETAILS, details.toString())
        } catch (e: Exception) {
            Log.w("Everybit", "Can't tell if a reminder is late: ${e.javaClass.simpleName}")
        }
    }
}
