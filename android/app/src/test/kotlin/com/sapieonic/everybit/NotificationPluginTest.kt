package com.sapieonic.everybit

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationManager
import android.content.Intent
import android.os.Looper
import com.dexterous.flutterlocalnotifications.FlutterLocalNotificationsPlugin
import com.dexterous.flutterlocalnotifications.ScheduledNotificationReceiver
import io.flutter.embedding.engine.plugins.FlutterPlugin
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.mockito.Mockito.mock
import org.mockito.Mockito.`when`
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowAlarmManager

/**
 * Everybit builds on names and files that the notification plugin keeps to
 * itself: LateEvening, LockScreenWords, AppParts and ReminderAlarms. So these
 * tests run the plugin as it is in this version of the app, from a reminder that
 * Dart sets to what is on the screen. When one fails after an update of the
 * plugin, read what the plugin changed.
 */
@RunWith(RobolectricTestRunner::class)
class NotificationPluginTest {
    private val dart = DartSide()
    /** One that never changes its clocks, as these tests run by the real one. */
    private val zone = ZoneId.of("Asia/Kolkata")
    private val manager = app.getSystemService(NotificationManager::class.java)

    @Before
    fun prepare() {
        val binding = mock(FlutterPlugin.FlutterPluginBinding::class.java)
        `when`(binding.applicationContext).thenReturn(app)
        `when`(binding.binaryMessenger).thenReturn(dart)
        FlutterLocalNotificationsPlugin().onAttachedToEngine(binding)
        ReminderAlarms.listen(app, dart)
        ShadowAlarmManager.setCanScheduleExactAlarms(true)
        setPhoneClock()
    }

    /** What AndroidNotificationDetails turns into on its way here, with what _look in Dart sets. */
    private fun look(evening: Boolean, staysMinutes: Int) = mapOf(
        "icon" to if (evening) "ic_evening" else "ic_reminder",
        "channelId" to if (evening) "evening" else "medicines",
        "channelName" to "Reminders", "channelDescription" to "", "channelShowBadge" to true, "channelAction" to 0,
        "channelBypassDnd" to false, "importance" to if (evening) 3 else 4, "priority" to if (evening) 0 else 1,
        "playSound" to true, "enableVibration" to true, "groupKey" to if (evening) "evening" else null,
        "setAsGroupSummary" to false, "groupAlertBehavior" to 0, "autoCancel" to true, "ongoing" to false,
        "silent" to false, "onlyAlertOnce" to true, "showWhen" to true, "usesChronometer" to false,
        "chronometerCountDown" to false, "showProgress" to false, "maxProgress" to 0, "progress" to 0,
        "indeterminate" to false, "enableLights" to false, "visibility" to if (evening) 1 else 0,
        "timeoutAfter" to staysMinutes * 60_000, "category" to "reminder", "fullScreenIntent" to false,
        "tag" to "slot", "colorized" to false, "audioAttributesUsage" to 5,
        "style" to 0, "styleInformation" to mapOf("htmlFormatContent" to false, "htmlFormatTitle" to false),
        "scheduleMode" to "exactAllowWhileIdle",
    )

    private val clock = DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ss")

    /** Sets a reminder as Dart does, and returns its alarm. */
    private fun set(evening: Boolean, due: LocalDateTime, staysMinutes: Int, weekly: Boolean = false): Intent {
        val answer = dart.call(
            "dexterous.com/flutter/local_notifications", "zonedSchedule",
            mapOf(
                "id" to if (evening) 1000001 else 3,
                "title" to if (evening) "Anything to log for Monday?" else "Metformin",
                "body" to if (evening) "Tap to add it." else "500 mg",
                // As writeEvening in evening_reminders.dart, and writeReminder for the other.
                "payload" to if (evening) """{"evening":"x","stays":$staysMinutes,"zone":"$zone","exact":true}""" else """{"slot":"x"}""",
                "platformSpecifics" to look(evening, staysMinutes),
                "timeZoneName" to zone.id, "scheduledDateTime" to clock.format(due),
            ) + if (weekly) mapOf("matchDateTimeComponents" to 1) else emptyMap(),
        )
        assertNull(answer.value)
        return alarm()
    }

    private fun alarm(): Intent {
        val alarms = shadowOf(app.getSystemService(AlarmManager::class.java)).scheduledAlarms
        return shadowOf(alarms.single().operation).savedIntent
    }

    private fun setFor() = dart.call(ReminderAlarms.CHANNEL, "setFor").value

    private fun shown(): Notification = manager.activeNotifications.single().notification

    /** The plugin's own word for it: it bundles a silent one with nothing, and lets only the bundle sound. */
    private val Notification.isSilent get() = groupAlertBehavior == Notification.GROUP_ALERT_SUMMARY

    /** On the minute, so that the clock times of the plugin lose nothing. */
    private val now: LocalDateTime = LocalDateTime.now(zone).withNano(0)

    @Test
    fun `it tells when a reminder comes next, and forgets one that has come`() {
        val due = now.plusDays(2)
        val alarm = set(evening = false, due, staysMinutes = 60)
        assertEquals(mapOf(3 to clock.format(due)), setFor())
        ReminderComes().receive(alarm)
        assertEquals(emptyMap<Int, String>(), setFor())
    }

    @Test
    fun `a weekly one is moved on by a week once it has come`() {
        val next = now.plusDays(3)
        val alarm = set(evening = true, next.minusWeeks(5), staysMinutes = 60, weekly = true)
        assertEquals(mapOf(1000001 to clock.format(next)), setFor())
        ReminderComes().receive(alarm)
        assertEquals(mapOf(1000001 to clock.format(next)), setFor())
        assertEquals("set again", ScheduledNotificationReceiver::class.java.name, alarm().component!!.className)
    }

    @Test
    fun `an evening reminder that is late leaves when its day ends`() {
        ReminderComes().receive(set(evening = true, now.minusMinutes(60), staysMinutes = 420))
        val left = shown().timeoutAfter
        val sixHours = TimeUnit.HOURS.toMillis(6)
        assertTrue("$left", left in sixHours - 60_000..sixHours)
        assertEquals("Anything to log for Monday?", shown().extras.getString(Notification.EXTRA_TITLE))
        assertTrue("it makes its sound", !shown().isSilent)
    }

    @Test
    fun `an evening reminder that comes after its day is silent and gone at once`() {
        ReminderComes().receive(set(evening = true, now.minusMinutes(500), staysMinutes = 420))
        // The phone here doesn't take it away by itself.
        assertEquals(1L, shown().timeoutAfter)
        assertTrue(shown().isSilent)
    }

    @Test
    fun `a weekly evening reminder that was silent once is not so the next time`() {
        // The plugin sets the next one with what it has just shown.
        val alarm = set(evening = true, now.minusMinutes(500), staysMinutes = 420, weekly = true)
        val late = org.json.JSONObject(alarm.getStringExtra("notificationDetails")!!)
            .put("scheduledDateTime", clock.format(now.minusMinutes(500)))
        ReminderComes().receive(alarm.putExtra("notificationDetails", late.toString()))
        assertTrue(shown().isSilent)

        val next = alarm()
        val saved = org.json.JSONObject(next.getStringExtra("notificationDetails")!!)
        ReminderComes().receive(next.putExtra("notificationDetails", saved.put("scheduledDateTime", clock.format(now)).toString()))
        assertTrue(!shown().isSilent)
        assertTrue(shown().timeoutAfter > 400 * 60_000)
    }

    @Test
    fun `a reminder of a medicine keeps its time, and gets words for the lock screen`() {
        ReminderComes().receive(set(evening = false, now.minusMinutes(60), staysMinutes = 420))
        assertEquals(420 * 60_000L, shown().timeoutAfter)
        assertEquals(Notification.VISIBILITY_PRIVATE, shown().visibility)
        shadowOf(Looper.getMainLooper()).idleFor(500, TimeUnit.MILLISECONDS)
        assertEquals("A dose is due", shown().publicVersion.extras.getString(Notification.EXTRA_TITLE))
        assertEquals("Metformin", shown().extras.getString(Notification.EXTRA_TITLE))
    }

    @Test
    fun `the evening reminder gets no words of a medicine`() {
        ReminderComes().receive(set(evening = true, now, staysMinutes = 420))
        assertEquals(Notification.VISIBILITY_PUBLIC, shown().visibility)
        shadowOf(Looper.getMainLooper()).idleFor(500, TimeUnit.MILLISECONDS)
        assertNull(shown().publicVersion)
    }

    @Test
    fun `the plugin sets its alarms for the receiver that AppParts replaces`() {
        val alarm = set(evening = false, now.plusDays(1), staysMinutes = 60)
        assertEquals(ScheduledNotificationReceiver::class.java.name, alarm.component!!.className)
    }

    @Test
    @Config(sdk = [28, 37])
    fun `from Android 9 on, only that receiver is replaced`() {
        assertEquals(AppParts::class.java.name, app.applicationInfo.appComponentFactory)
        val loader = javaClass.classLoader!!
        val receivers = app.packageManager
            .getPackageInfo(app.packageName, android.content.pm.PackageManager.GET_RECEIVERS).receivers!!.map { it.name }
        assertTrue("$receivers", ScheduledNotificationReceiver::class.java.name in receivers)
        for (name in receivers) {
            val made = AppParts().instantiateReceiver(loader, name, null).javaClass.name
            val expected = if (name == ScheduledNotificationReceiver::class.java.name) ReminderComes::class.java.name else name
            assertEquals(expected, made)
        }
        assertNotNull(AppParts().instantiateActivity(loader, MainActivity::class.java.name, null) as MainActivity)
    }
}
