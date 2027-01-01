package com.sapieonic.everybit

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.os.Looper
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowLooper

@RunWith(RobolectricTestRunner::class)
class LockScreenWordsTest {
    private val manager = app.getSystemService(NotificationManager::class.java)

    @Before
    fun prepare() {
        setPhoneClock(secondsAgo = 6)
        manager.createNotificationChannel(
            NotificationChannel("medicines", "Medicines", NotificationManager.IMPORTANCE_HIGH),
        )
    }

    private fun reminder(change: Notification.Builder.() -> Unit = {}): Notification =
        Notification.Builder(app, "medicines")
            .setSmallIcon(R.drawable.ic_reminder)
            .setContentTitle("Metformin")
            .setContentText("500 mg, Monday 09:00")
            .setCategory(Notification.CATEGORY_REMINDER)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setOnlyAlertOnce(true)
            .setWhen(1_700_000_000_000)
            .addAction(Notification.Action.Builder(null, "Taken", tap()).build())
            .apply(change)
            .build()

    private fun tap() =
        PendingIntent.getActivity(app, 0, Intent(app, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)

    private fun show(tag: String?, id: Int, notification: Notification) {
        setPhoneClock()
        manager.notify(tag, id, notification)
    }

    private fun shown(tag: String?, id: Int): Notification =
        manager.activeNotifications.single { it.tag == tag && it.id == id }.notification

    private fun soon(millis: Long = 500) = shadowOf(Looper.getMainLooper()).idleFor(millis, TimeUnit.MILLISECONDS)

    private fun Notification.text(what: String) = extras.getCharSequence(what)?.toString()

    @Test
    fun `a private reminder gets words for the lock screen that name nothing`() {
        show("dose", 5, reminder())
        LockScreenWords.addSoon(app)
        soon(499)
        assertNull("Android needs a moment to list it", shown("dose", 5).publicVersion)
        soon(1)

        val whole = shown("dose", 5)
        val words = whole.publicVersion
        assertEquals("A dose is due", words.text(Notification.EXTRA_TITLE))
        assertEquals(1_700_000_000_000, words.`when`)
        assertTrue(words.extras.getBoolean(Notification.EXTRA_SHOW_WHEN))
        assertEquals("medicines", words.channelId)
        assertNotNull("Android refuses one without an icon", words.smallIcon)
        for (key in words.extras.keySet()) {
            val value = words.extras.get(key).toString()
            assertTrue("$key: $value", "Metformin" !in value && "500 mg" !in value)
        }
        assertNull("no Taken button there", words.actions)
    }

    @Test
    fun `the reminder itself stays as it was, in its own place, without another sound`() {
        show("dose", 5, reminder())
        LockScreenWords.addSoon(app)
        soon()
        assertEquals("not a second one", 1, manager.activeNotifications.size)
        val whole = shown("dose", 5)
        assertEquals("Metformin", whole.text(Notification.EXTRA_TITLE))
        assertEquals("500 mg, Monday 09:00", whole.text(Notification.EXTRA_TEXT))
        assertEquals("Taken", whole.actions.single().title)
        assertTrue(whole.flags and Notification.FLAG_ONLY_ALERT_ONCE != 0)
    }

    @Test
    fun `several that come together all get them`() {
        for (id in 1..3) show("dose$id", 7, reminder())
        LockScreenWords.addSoon(app)
        soon()
        for (id in 1..3) assertNotNull(shown("dose$id", 7).publicVersion)
    }

    @Test
    fun `only private reminders get them`() {
        show("evening", 1, reminder { setVisibility(Notification.VISIBILITY_PUBLIC) })
        show("secret", 2, reminder { setVisibility(Notification.VISIBILITY_SECRET) })
        show("other", 3, reminder { setCategory(Notification.CATEGORY_MESSAGE) })
        show("none", 4, reminder { setCategory(null) })
        LockScreenWords.addSoon(app)
        soon()
        assertEquals(List(4) { null }, manager.activeNotifications.map { it.notification.publicVersion })
    }

    @Test
    fun `one that has words already keeps them`() {
        val own = Notification.Builder(app, "medicines").setSmallIcon(R.drawable.ic_reminder).setContentTitle("Mine").build()
        show("dose", 5, reminder { setPublicVersion(own) })
        LockScreenWords.addSoon(app)
        soon()
        assertEquals("Mine", shown("dose", 5).publicVersion.text(Notification.EXTRA_TITLE))
    }

    @Test
    fun `one that is there for longer is left alone, as it would stay longer`() {
        manager.notify("old", 1, reminder()) // Six seconds ago. See prepare.
        show("new", 2, reminder())
        val old = shown("old", 1)
        LockScreenWords.addSoon(app)
        soon()
        assertNull(shown("old", 1).publicVersion)
        assertSame("not even shown again", old, shown("old", 1))
        assertNotNull(shown("new", 2).publicVersion)
    }

    @Test
    fun `one that was answered in the meantime doesn't come back`() {
        show("dose", 5, reminder())
        LockScreenWords.addSoon(app)
        manager.cancel("dose", 5)
        soon()
        assertEquals(0, manager.activeNotifications.size)
    }

    @Test
    fun `it says when it is done, once, whatever happens`() {
        fun times(context: Context): Int {
            var times = 0
            LockScreenWords.addSoon(context) { times++ }
            assertEquals("not before", 0, times)
            ShadowLooper.idleMainLooper(10, TimeUnit.SECONDS)
            return times
        }
        assertEquals("with nothing to do", 1, times(app))
        show("dose", 5, reminder())
        assertEquals(1, times(app))
        // A phone whose notification service fails.
        val broken = object : ContextWrapper(app) {
            override fun getApplicationContext() = this
            override fun getSystemService(name: String): Any? =
                if (name == Context.NOTIFICATION_SERVICE) throw SecurityException("no") else super.getSystemService(name)
        }
        assertEquals(1, times(broken))
    }
}
