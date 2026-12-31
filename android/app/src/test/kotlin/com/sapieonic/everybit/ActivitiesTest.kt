package com.sapieonic.everybit

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Looper
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController

/** MainActivity and HealthPrivacyActivity, with all plugins of the app. */
@RunWith(RobolectricTestRunner::class)
class ActivitiesTest {
    @get:Rule
    val flutter = FakeFlutter()

    private fun open(intent: Intent, saved: Bundle? = null): ActivityController<MainActivity> =
        Robolectric.buildActivity(MainActivity::class.java, intent).also { it.begin(saved) }
            .also { shadowOf(Looper.getMainLooper()).idle() }

    private fun ActivityController<MainActivity>.begin(saved: Bundle?) =
        if (saved == null) create().start().resume() else create(saved).start().restoreInstanceState(saved).resume()

    /** What Android starts for a tap on a reminder. See createNotification in the plugin. */
    private val reminderTap = Intent(app, MainActivity::class.java).setAction("SELECT_NOTIFICATION")
        .putExtra("notificationId", 1000001).putExtra("payload", "for Monday")

    private val widgetTap = Intent(app, MainActivity::class.java)
        .setAction(HomeWidgetLaunchIntent.HOME_WIDGET_LAUNCH_ACTION).setData(Uri.parse("everybit://open/add"))

    /** What Dart learns of the tap that started the app. */
    private fun reminderPayload(): Any? {
        val details = flutter.engines.last()
            .call("dexterous.com/flutter/local_notifications", "getNotificationAppLaunchDetails").value as Map<*, *>
        if (details["notificationLaunchedApp"] != true) return null
        return (details["notificationResponse"] as Map<*, *>)["payload"]
    }

    private fun widgetLink() = flutter.engines.last().call("home_widget", "initiallyLaunchedFromHomeWidget").value

    @Test
    fun `a tap that starts the app reaches Dart`() {
        open(reminderTap)
        assertEquals("for Monday", reminderPayload())
        open(widgetTap)
        assertEquals("everybit://open/add", widgetLink())
        assertNull(reminderPayload())
    }

    @Test
    fun `made anew after Android stopped the app, the activity has forgotten the tap`() {
        for (tap in listOf(reminderTap, widgetTap)) {
            val saved = Bundle()
            open(tap).pause().stop().saveInstanceState(saved).destroy()
            val again = open(tap, saved).get()
            assertNull(reminderPayload())
            assertNull(widgetLink())
            assertEquals(Intent.ACTION_MAIN, again.intent.action)
            assertNull(again.intent.extras)
        }
    }

    @Test
    fun `a tap while the app is open is still seen`() {
        val activity = open(Intent(Intent.ACTION_MAIN))
        activity.newIntent(reminderTap)
        val sent = flutter.engines.single().sent.filter { it.first == "dexterous.com/flutter/local_notifications" }
        val call = DartSide.CODEC.decodeMethodCall(sent.single().second!!.apply { rewind() })
        assertEquals("didReceiveNotificationResponse", call.method)
        assertEquals("for Monday", (call.arguments as Map<*, *>)["payload"])
    }

    @Test
    fun `no other app chooses the screen that opens`() {
        for (
            intent in listOf(
                Intent(Intent.ACTION_VIEW, Uri.parse("everybit://open/settings?delete=all")),
                Intent(Intent.ACTION_VIEW, Uri.parse("https://example.com/medicines")),
                Intent(Intent.ACTION_MAIN).putExtra("route", "/medicines"),
                widgetTap,
            )
        ) {
            val activity = open(intent)
            activity.newIntent(intent)
            shadowOf(Looper.getMainLooper()).idle()
            val sent = flutter.engines.last().sent.filter { it.first == "flutter/navigation" }
                .map { io.flutter.plugin.common.JSONMethodCodec.INSTANCE.decodeMethodCall(it.second!!.apply { rewind() }) }
            assertEquals("$intent", listOf("setInitialRoute /"), sent.map { "${it.method} ${it.arguments}" })
        }
    }

    @Test
    fun `it starts the app itself, and answers on each channel of its own`() {
        open(Intent(Intent.ACTION_MAIN))
        val engine = flutter.engines.single()
        assertEquals("main", engine.started.single().function)
        assertEquals("unsupported", engine.call("everybit/phone_ai", "status").value)
        assertEquals(emptyMap<Int, String>(), engine.call(ReminderAlarms.CHANNEL, "setFor").value)
        assertFalse(engine.call("everybit/health_connect", "openSettings").isUnknownMethod)
    }

    @Test
    fun `once it is closed, nothing answers any more`() {
        open(Intent(Intent.ACTION_MAIN)).pause().stop().destroy()
        assertFalse(flutter.engines.single().isRunning)
    }

    @Test
    fun `the page on privacy runs nothing but itself`() {
        Robolectric.buildActivity(HealthPrivacyActivity::class.java).setup()
        val engine = flutter.engines.single()
        assertEquals("healthPrivacyMain", engine.started.single().function)
        for (channel in listOf("everybit/phone_ai", ReminderAlarms.CHANNEL, "everybit/health_connect")) {
            assertTrue(channel, engine.call(channel, "status").isUnknownMethod)
        }
        assertTrue(Regex("""@pragma\('vm:entry-point'\)\s+void healthPrivacyMain\(\)""").containsMatchIn(projectFile("lib/main.dart").readText()))
    }
}
