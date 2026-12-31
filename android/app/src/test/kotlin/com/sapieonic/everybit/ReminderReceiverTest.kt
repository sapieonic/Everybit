package com.sapieonic.everybit

import android.content.BroadcastReceiver
import android.content.Intent
import android.os.Looper
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowBroadcastPendingResult
import org.robolectric.util.ReflectionHelpers
import org.robolectric.util.ReflectionHelpers.ClassParameter

@RunWith(RobolectricTestRunner::class)
class ReminderReceiverTest {
    @get:Rule
    val flutter = FakeFlutter()

    /** Sends [action] as Android does. The result is done once Android may put the app to sleep. */
    private fun send(action: String?): Future<*> {
        val pending = ReflectionHelpers.callStaticMethod<BroadcastReceiver.PendingResult>(
            ShadowBroadcastPendingResult::class.java, "create",
            ClassParameter.from(Int::class.javaPrimitiveType, 0),
            ClassParameter.from(String::class.java, null),
            ClassParameter.from(android.os.Bundle::class.java, null),
            ClassParameter.from(Boolean::class.javaPrimitiveType, false),
        )
        val receiver = ReminderReceiver()
        ReflectionHelpers.callInstanceMethod<Unit>(
            receiver, "setPendingResult", ClassParameter.from(BroadcastReceiver.PendingResult::class.java, pending),
        )
        receiver.receive(Intent(action))
        return shadowOf(pending).future
    }

    private fun later(millis: Long) = shadowOf(Looper.getMainLooper()).idleFor(millis, TimeUnit.MILLISECONDS)

    @Test
    fun `after a restart, an update, or a new clock, zone or permission, it rebuilds the reminders`() {
        for (
            action in listOf(
                "android.intent.action.BOOT_COMPLETED",
                "android.intent.action.MY_PACKAGE_REPLACED",
                "android.intent.action.TIMEZONE_CHANGED",
                "android.intent.action.TIME_SET",
                "android.app.action.SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED",
            )
        ) {
            send(action)
            assertEquals(
                action,
                listOf(FakeFlutter.Started("package:everybit/platform/reminder_background.dart", "rebuildReminders")),
                flutter.engines.last().started,
            )
        }
        assertEquals(5, flutter.engines.size)
    }

    @Test
    fun `anything else starts nothing`() {
        for (action in listOf(null, "", "android.intent.action.LOCKED_BOOT_COMPLETED", "com.example.REBUILD")) send(action)
        assertEquals(0, flutter.engines.size)
    }

    @Test
    fun `Dart can ask all it needs while it works`() {
        send(Intent.ACTION_BOOT_COMPLETED)
        val engine = flutter.engines.single()
        assertEquals(emptyMap<Int, String>(), engine.call(ReminderAlarms.CHANNEL, "setFor").value)
        assertTrue(engine.isRunning)
    }

    @Test
    fun `when Dart is done, the app may sleep and the engine goes`() {
        val asleep = send(Intent.ACTION_TIMEZONE_CHANGED)
        val engine = flutter.engines.single()
        assertFalse(asleep.isDone)
        assertEquals("it still gets its answer", null, engine.call(ReminderAlarms.CHANNEL, "done").value)
        assertTrue(asleep.isDone)
        assertFalse(engine.isRunning)
        later(20_000) // The latest moment passes without a second end.
    }

    @Test
    fun `when Dart takes too long, the app may sleep before Android complains`() {
        val asleep = send(Intent.ACTION_TIMEZONE_CHANGED)
        val engine = flutter.engines.single()
        later(8_999)
        assertFalse(asleep.isDone)
        later(1)
        assertTrue(asleep.isDone)
        assertTrue("Dart may still finish", engine.isRunning)
        engine.call(ReminderAlarms.CHANNEL, "done")
        assertFalse(engine.isRunning)
    }

    @Test
    @Config(sdk = [37])
    fun `the manifest names what it listens to, and nothing it ignores`() {
        val named = org.w3c.dom.Element::class.java.let {
            val xml = javax.xml.parsers.DocumentBuilderFactory.newInstance().newDocumentBuilder()
                .parse(projectFile("android/app/src/main/AndroidManifest.xml"))
            val receivers = xml.getElementsByTagName("receiver")
            val own = (0 until receivers.length).map { i -> receivers.item(i) as org.w3c.dom.Element }
                .single { e -> e.getAttribute("android:name") == ".ReminderReceiver" }
            val actions = own.getElementsByTagName("action")
            (0 until actions.length).map { i -> (actions.item(i) as org.w3c.dom.Element).getAttribute("android:name") }
        }
        for (action in named) send(action)
        assertEquals(5, named.size)
        assertEquals(5, flutter.engines.size)
    }
}
