package com.sapieonic.everybit

import android.database.DatabaseUtils
import com.google.android.datatransport.Encoding
import com.google.android.datatransport.Event
import com.google.android.datatransport.cct.CCTDestination
import com.google.android.datatransport.runtime.TransportRuntime
import java.util.Optional
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/**
 * Google's library for the AI on the phone reports its own use. The app may go
 * online, so only what AndroidManifest.xml takes out keeps those reports from
 * being sent. This hands in a report as that library does.
 */
@RunWith(RobolectricTestRunner::class)
class NoReportsTest {
    @Test
    fun `a report of Google's library is dropped at once, and not kept for later`() {
        TransportRuntime.initialize(app)
        val answers = LinkedBlockingQueue<Optional<Exception>>()
        TransportRuntime.getInstance().newFactory(CCTDestination.INSTANCE)
            .getTransport("FIREBASE_ML_SDK", ByteArray::class.java, Encoding.of("proto")) { it }
            .schedule(Event.ofTelemetry(byteArrayOf(1))) { answers.add(Optional.ofNullable(it)) }

        // Nothing at all means that it was taken.
        val answer = answers.poll(30, TimeUnit.SECONDS)
        assertNotNull("no answer", answer)
        val why = answer!!.orElse(null)
        assertTrue("$why", why is IllegalArgumentException)
        assertEquals("Transport backend 'cct' is not registered", why!!.message)

        // The library makes a file for reports that wait. It has to stay empty.
        val waiting = app.databaseList().filter { "datatransport" in it && !it.endsWith("-journal") }
        for (name in waiting) {
            app.openOrCreateDatabase(name, 0, null).use { db ->
                val tables = db.rawQuery("SELECT name FROM sqlite_master WHERE name IN ('events', 'event_payloads')", null)
                    .use { c -> generateSequence { if (c.moveToNext()) c.getString(0) else null }.toList() }
                for (table in tables) assertEquals(table, 0, DatabaseUtils.queryNumEntries(db, table))
            }
        }
    }
}
