package com.sapieonic.everybit

import android.content.Context
import es.antonborri.home_widget.HomeWidgetPlugin
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.ZoneId
import org.json.JSONArray
import org.json.JSONObject

class LogButton(val title: String, val detail: String, val code: String)

class DayNumber(val label: String, val value: String, val isEmpty: Boolean)

/** A short message. [undo] is the entry that Undo removes. */
class Note(val text: String, val undo: String?, val isProblem: Boolean)

/**
 * What the widget shows, read from what lib/platform/home_screen.dart left in
 * SharedPreferences. See there for what may be stored, and why it is so little.
 */
class WidgetState(
    /** Null until the app has handed over its first numbers. */
    val content: Content?,
    val note: Note?,
    /** When it has to be drawn again although nothing new was saved. */
    val redrawAt: Instant,
) {
    class Content(
        val buttons: List<LogButton>,
        val numbers: List<DayNumber>,
        val syncedAt: Instant?,
    )

    companion object {
        // The same names as in home_screen.dart.
        private const val CONTENT = "content"
        private const val NOTE = "note"

        /** A day runs from 04:00 to 04:00, as in lib/domain/day.dart. */
        private const val DAY_START_HOUR = 4

        /** A tap that has had no answer for this long is worth a word. */
        private const val LATE_SECONDS = 20L
        private const val FORGET_SECONDS = 10 * 60L

        // Takes a moment, not a clock time: one hour a year comes twice.
        fun read(context: Context, now: Instant = Instant.now()): WidgetState {
            val stored = HomeWidgetPlugin.getData(context)
            val zone = ZoneId.systemDefault()
            val today = LocalDateTime.ofInstant(now, zone).minusHours(DAY_START_HOUR.toLong()).toLocalDate()
            var redrawAt =
                today.plusDays(1).atTime(LocalTime.of(DAY_START_HOUR, 0)).atZone(zone).toInstant()

            var note: Note? = null
            // Another version of the app may have stored something else, in both. Then
            // the widget does without, until the app or a tap stores a new one.
            parse(stored.getString(NOTE, null))?.let { json ->
                runCatching {
                    val until = Instant.ofEpochMilli(json.getLong("until"))
                    val late = if (json.has("late")) Instant.ofEpochMilli(json.getLong("late")) else null
                    if (now < until) {
                        val isLate = late != null && now >= late
                        note = Note(
                            if (isLate) context.getString(R.string.widget_late) else json.getString("text"),
                            if (json.has("undo")) json.getString("undo") else null,
                            isLate || json.optBoolean("problem"),
                        )
                        redrawAt = minOf(redrawAt, if (late == null || isLate) until else late)
                    } else {
                        stored.edit().remove(NOTE).apply()
                    }
                }
            }
            val content = parse(stored.getString(CONTENT, null))?.let {
                runCatching { content(it, today) }.getOrNull()
            }
            return WidgetState(content, note, redrawAt)
        }

        /** Shows [text] until the background work answers with a note of its own. */
        fun waitFor(context: Context, text: String, now: Instant = Instant.now()) {
            val note = JSONObject()
                .put("text", text)
                .put("late", now.plusSeconds(LATE_SECONDS).toEpochMilli())
                .put("until", now.plusSeconds(FORGET_SECONDS).toEpochMilli())
            HomeWidgetPlugin.getData(context).edit().putString(NOTE, note.toString()).apply()
        }

        fun clear(context: Context) {
            HomeWidgetPlugin.getData(context).edit().clear().apply()
        }

        private fun content(json: JSONObject, today: LocalDate): Content {
            // Once the day is over, its numbers must not pass for today's. The
            // app replaces them the next time it runs.
            val dayIsOver = json.getString("day") != today.toString()
            return Content(
                buttons = json.getJSONArray("buttons").objects().map {
                    LogButton(it.getString("title"), it.getString("detail"), it.getString("code"))
                },
                numbers = json.getJSONArray("numbers").objects().mapNotNull {
                    val empty = if (it.has("empty")) it.getString("empty") else null
                    val value = if (dayIsOver) empty else it.getString("value")
                    value?.let { v -> DayNumber(it.getString("label"), v, v == NOTHING) }
                },
                syncedAt = if (json.has("synced")) Instant.ofEpochMilli(json.getLong("synced")) else null,
            )
        }

        /** What the app shows for "nothing logged". TalkBack can't read a dash. */
        private const val NOTHING = "–"

        private fun parse(text: String?): JSONObject? =
            text?.let { runCatching { JSONObject(it) }.getOrNull() }

        private fun JSONArray.objects() = (0 until length()).map { getJSONObject(it) }
    }
}
