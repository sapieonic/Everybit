package com.sapieonic.everybit

import android.content.Intent
import java.time.Duration
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class LateEveningTest {
    // Not the zone of the reminders below: only the one they name counts.
    @get:Rule
    val zone = InZone("Asia/Tokyo")

    private val berlin = "Europe/Berlin"

    private fun at(wall: String, zone: String = berlin): Instant =
        LocalDateTime.parse(wall).atZone(ZoneId.of(zone)).toInstant()

    /** What the plugin puts in the alarm, for 21:00 on a day that ends 7 hours later. */
    private fun details(
        due: String,
        weekly: Boolean = false,
        zone: String = berlin,
        stays: Int = 420,
    ): JSONObject = JSONObject()
        .put("id", 1000001)
        .put("title", "Anything to log for Monday?")
        .put("channelId", "evening")
        .put("payload", """{"evening":"x","stays":$stays,"zone":"$zone","exact":true}""")
        .put("timeZoneName", zone)
        .put("scheduledDateTime", due)
        .put("timeoutAfter", stays * 60_000L)
        .put("silent", false)
        .apply { if (weekly) put("matchDateTimeComponents", "DayOfWeekAndTime") }

    private fun fit(details: String, now: Instant): String? {
        val intent = Intent().putExtra("notificationDetails", details).putExtra("other", 7)
        LateEvening.fit(intent, now)
        assertEquals("only the one text is changed", setOf("notificationDetails", "other"), intent.extras!!.keySet())
        return intent.getStringExtra("notificationDetails")
    }

    /** How long it stays on the screen, or null when it leaves at once, without a sound. */
    private fun stays(details: JSONObject, now: Instant): Duration? {
        val fitted = JSONObject(fit(details.toString(), now)!!)
        if (fitted.getBoolean("silent")) {
            assertEquals("0 would mean for ever", 1L, fitted.getLong("timeoutAfter"))
            return null
        }
        return Duration.ofMillis(fitted.getLong("timeoutAfter"))
    }

    @Test
    fun `one that comes on time stays until 04_00`() {
        assertEquals(Duration.ofHours(7), stays(details("2026-03-09T21:00:00"), at("2026-03-09T21:00")))
    }

    @Test
    fun `one that comes late still leaves at 04_00`() {
        val monday = details("2026-03-09T21:00:00")
        assertEquals(Duration.ofMinutes(260), stays(monday, at("2026-03-09T23:40")))
        assertEquals(Duration.ofMillis(1), stays(monday, at("2026-03-10T04:00").minusMillis(1)))
    }

    @Test
    fun `one that comes after its day makes no sound and leaves at once`() {
        val monday = details("2026-03-09T21:00:00")
        assertNull(stays(monday, at("2026-03-10T04:00")))
        assertNull(stays(monday, at("2026-03-10T09:00")))
        assertNull("a single one, a week later", stays(monday, at("2026-03-16T21:00")))
    }

    @Test
    fun `a quiet one from last time makes a sound again, and stays its own time`() {
        // The plugin keeps what it showed last for the next week.
        val again = details("2026-03-16T21:00:00", weekly = true).put("silent", true).put("timeoutAfter", 1)
        assertEquals(Duration.ofHours(7), stays(again, at("2026-03-16T21:00")))
    }

    @Test
    fun `a weekly one with its first date still behind counts from the latest of its days`() {
        // The phone was off, so the plugin never moved it on.
        val monday = details("2026-03-09T21:00:00", weekly = true)
        assertEquals("three weeks later, on time", Duration.ofHours(7), stays(monday, at("2026-03-30T21:00")))
        assertEquals("three weeks later, late", Duration.ofHours(5), stays(monday, at("2026-03-30T23:00")))
        assertNull("the morning after", stays(monday, at("2026-03-31T09:00")))
        assertNull("just before the next one", stays(monday, at("2026-03-30T20:59")))
        assertNull("after a year, on a Sunday", stays(monday, at("2027-03-07T12:00")))
    }

    @Test
    fun `a clock that went back doesn't cut it short`() {
        for (weekly in listOf(false, true)) {
            assertEquals(Duration.ofHours(8), stays(details("2026-03-09T21:00:00", weekly), at("2026-03-09T20:00")))
        }
    }

    @Test
    fun `the day ends at 04_00 on the clock, in nights with an hour more or less`() {
        // Berlin goes forward on 29 March 2026 and back on 25 October.
        assertEquals(Duration.ofHours(6), stays(details("2026-03-28T21:00:00"), at("2026-03-28T21:00")))
        assertEquals(Duration.ofHours(8), stays(details("2026-10-24T21:00:00"), at("2026-10-24T21:00")))
        // A weekly one that was first due before the change.
        assertEquals(Duration.ofHours(7), stays(details("2026-03-28T21:00:00", weekly = true), at("2026-04-04T21:00")))
        assertEquals("due at the hour that is left out", Duration.ofMinutes(60), stays(details("2026-03-29T02:30:00", stays = 90), at("2026-03-29T03:00")))
    }

    @Test
    fun `it goes by the zone the reminder was set for`() {
        val ny = details("2026-03-09T21:00:00", zone = "America/New_York")
        assertEquals(Duration.ofHours(7), stays(ny, at("2026-03-09T21:00", "America/New_York")))
        assertEquals("22:00 there is 03:00 in Berlin", Duration.ofHours(6), stays(ny, at("2026-03-10T03:00")))
    }

    @Test
    fun `reminders of medicines, and what it can't read, are left as they were`() {
        val now = at("2026-03-12T21:00") // Any of these would be late.
        val due = "2026-03-09T21:00:00"
        for (
            text in listOf(
                details(due).put("channelId", "medicines").toString(),
                details(due).apply { remove("channelId") }.toString(),
                details(due).put("payload", "").toString(),
                details(due).put("payload", """{"evening":"x"}""").toString(),
                details(due).put("payload", """{"stays":"long"}""").toString(),
                details(due).apply { remove("payload") }.toString(),
                details(due).put("timeZoneName", "Mars/Base").toString(),
                details(due).apply { remove("timeZoneName") }.toString(),
                details("tomorrow").toString(),
                details(due).apply { remove("scheduledDateTime") }.toString(),
                "", "null", "[]", "{", "nonsense",
            )
        ) {
            assertEquals(text, fit(text, now))
        }
    }

    @Test
    fun `an alarm without any details stays without`() {
        val intent = Intent().putExtra("notification_id", 3)
        LateEvening.fit(intent)
        assertEquals(setOf("notification_id"), intent.extras!!.keySet())
    }
}
