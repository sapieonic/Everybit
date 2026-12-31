package com.sapieonic.everybit

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.os.Looper
import android.provider.Settings
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf

@RunWith(RobolectricTestRunner::class)
class ReminderAlarmsTest {
    private val dart = DartSide()
    private var done = 0

    init {
        ReminderAlarms.listen(app, dart) { done++ }
    }

    private fun ask(method: String) = dart.call(ReminderAlarms.CHANNEL, method)

    private fun saved(json: String?) = app.getSharedPreferences("scheduled_notifications", Context.MODE_PRIVATE)
        .edit().putString("scheduled_notifications", json).commit()

    @Test
    fun `it tells when each reminder comes next, by its number`() {
        saved(
            """[{"id":3,"title":"Metformin","scheduledDateTime":"2026-03-09T09:00:00","timeZoneName":"Europe/Berlin"},
                {"id":1000001,"scheduledDateTime":"2026-03-09T21:00:00"},
                {"id":9,"title":"Without a time"}]""",
        )
        assertEquals(mapOf(3 to "2026-03-09T09:00:00", 1000001 to "2026-03-09T21:00:00"), ask("setFor").value)
    }

    @Test
    fun `with nothing saved, or what it can't read, it knows of none`() {
        for (json in listOf(null, "", "[]", "{}", "null", "nonsense", "[1]", """[{"scheduledDateTime":"2026-03-09T09:00:00"}]""")) {
            saved(json)
            assertEquals(json, emptyMap<Int, String>(), ask("setFor").value)
        }
    }

    @Test
    fun `it tells which clock the phone shows`() {
        for ((setting, is24) in listOf("24" to true, "12" to false)) {
            Settings.System.putString(app.contentResolver, Settings.System.TIME_12_24, setting)
            assertEquals(is24, ask("hours24").value)
        }
    }

    @Test
    fun `it answers at once, and adds the words for the lock screen soon after`() {
        setPhoneClock()
        val manager = app.getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel("medicines", "Medicines", NotificationManager.IMPORTANCE_HIGH))
        manager.notify(
            "dose", 1,
            Notification.Builder(app, "medicines").setSmallIcon(R.drawable.ic_reminder)
                .setCategory(Notification.CATEGORY_REMINDER).setVisibility(Notification.VISIBILITY_PRIVATE).build(),
        )
        assertNull(ask("lockScreenWords").value)
        shadowOf(Looper.getMainLooper()).idleFor(500, TimeUnit.MILLISECONDS)
        assertNotNull(manager.activeNotifications.single().notification.publicVersion)
    }

    @Test
    fun `it passes on that the work is done, after answering`() {
        assertEquals(0, done)
        assertNull(ask("done").value)
        assertEquals(1, done)
    }

    @Test
    fun `it answers nothing else`() {
        assertTrue(ask("cancelAll").isUnknownMethod)
        assertEquals(0, done)
    }
}
