package com.sapieonic.everybit

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
class HealthConnectSettingsTest {
    /** A phone whose answer to each screen the test chooses. */
    class Phone : Activity() {
        val asked = ArrayList<Intent>()
        var open: (Intent) -> Unit = {}
        override fun startActivity(intent: Intent) {
            asked += intent
            open(intent)
        }
    }

    private val phone: Phone = Robolectric.buildActivity(Phone::class.java).get()
    private val dart = DartSide()

    init {
        HealthConnectSettings(phone).listen(dart)
    }

    private fun open() = dart.call("everybit/health_connect", "openSettings").value

    private val page = "android.health.connect.action.MANAGE_HEALTH_PERMISSIONS"
    private val front = "android.health.connect.action.HEALTH_HOME_SETTINGS"

    @Test
    @Config(sdk = [34, 37])
    fun `from Android 14 on, it opens Everybit's own page`() {
        assertEquals(true, open())
        assertEquals(listOf(page), phone.asked.map { it.action })
        assertEquals(app.packageName, phone.asked.single().getStringExtra(Intent.EXTRA_PACKAGE_NAME))
    }

    @Test
    @Config(sdk = [34, 37])
    fun `a phone that lacks that page, or won't show it, gets the front page`() {
        for (refusal in listOf(ActivityNotFoundException(), SecurityException())) {
            phone.asked.clear()
            phone.open = { if (it.action == page) throw refusal }
            assertEquals(true, open())
            assertEquals(listOf(page, front), phone.asked.map { it.action })
        }
    }

    @Test
    @Config(sdk = [26, 33])
    fun `before Android 14, Health Connect is an app with a screen of its own`() {
        assertEquals(true, open())
        assertEquals(listOf("androidx.health.ACTION_HEALTH_CONNECT_SETTINGS"), phone.asked.map { it.action })
    }

    @Test
    @Config(sdk = [26, 33, 37])
    fun `it says so when the phone has none of them`() {
        phone.open = { throw ActivityNotFoundException() }
        assertEquals(false, open())
    }

    @Test
    fun `it answers nothing else`() {
        assertTrue(dart.call("everybit/health_connect", "openEverything").isUnknownMethod)
        assertEquals(0, phone.asked.size)
    }
}
