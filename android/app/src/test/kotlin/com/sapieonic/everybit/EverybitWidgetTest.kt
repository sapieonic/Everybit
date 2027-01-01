package com.sapieonic.everybit

import android.app.AlarmManager
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.SystemClock
import android.view.View
import android.widget.TextView
import androidx.work.Configuration
import androidx.work.ListenableWorker
import androidx.work.Worker
import androidx.work.WorkerFactory
import androidx.work.WorkerParameters
import androidx.work.testing.SynchronousExecutor
import androidx.work.testing.WorkManagerTestInitHelper
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.loader.FlutterLoader
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import java.util.concurrent.TimeUnit
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.mockito.Mockito.mock
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowSystemClock

/** The widget from a tap to what is asked of homeScreenTapped in lib/platform/home_screen.dart. */
@RunWith(RobolectricTestRunner::class)
class EverybitWidgetTest {
    private val manager = AppWidgetManager.getInstance(app)
    private val alarms = app.getSystemService(AlarmManager::class.java)

    /** Each link that home_widget passes to Dart. */
    private val asked = ArrayList<Uri>()

    // Dart's side has no way to run here, so home_widget's work ends where it would start.
    private val factory = object : WorkerFactory() {
        override fun createWorker(appContext: Context, workerClassName: String, workerParameters: WorkerParameters): ListenableWorker {
            assertEquals("es.antonborri.home_widget.HomeWidgetBackgroundWorker", workerClassName)
            return object : Worker(appContext, workerParameters) {
                override fun doWork(): Result {
                    asked += Uri.parse(inputData.getString("uri_data"))
                    return Result.success()
                }
            }
        }
    }

    @Before
    fun prepare() {
        FlutterInjector.setInstance(
            FlutterInjector.Builder().setFlutterLoader(mock(FlutterLoader::class.java)).build(),
        )
        WorkManagerTestInitHelper.initializeTestWorkManager(
            app,
            Configuration.Builder().setExecutor(SynchronousExecutor()).setWorkerFactory(factory).build(),
        )
        // A widget counts double taps by the time since the phone started, and
        // each test starts the phone anew. So let some time go by.
        startedAt += 60_000
        SystemClock.setCurrentTimeMillis(startedAt)
    }

    @After
    fun tidyUp() = FlutterInjector.reset()

    private fun storeToday(vararg usuals: String) {
        val today = LocalDateTime.now().minusHours(4).toLocalDate()
        store(
            "content",
            """{"day":"$today","buttons":[${usuals.joinToString { """{"title":"$it","detail":"1 cup","code":"$it-code"}""" }}],
                "numbers":[{"label":"Water","value":"750 ml","empty":"–"}]}""",
        )
    }

    private fun addWidget(): Int = shadowOf(manager).createWidget(EverybitWidget::class.java, R.layout.widget_message)

    private fun view(id: Int): View = shadowOf(manager).getViewFor(id)

    private fun words(id: Int) = view(id).words()

    /** Taps what TalkBack calls [name], and delivers what the tap sends. */
    private fun tap(id: Int, name: String) {
        shadowOf(app).clearBroadcastIntents()
        view(id).shown().single { it.contentDescription?.toString() == name || (it as? TextView)?.text?.toString() == name && it.hasOnClickListeners() }
            .performClick()
        EverybitWidget().receive(shadowOf(app).broadcastIntents.single())
    }

    private fun send(action: String, data: Uri? = null) = EverybitWidget().receive(Intent(action).setData(data))

    /** The alarms of the widget. WorkManager has one of its own. */
    private fun redraws() = shadowOf(alarms).scheduledAlarms
        .filter { shadowOf(it.operation).savedIntent.component?.className == EverybitWidget::class.java.name }

    private fun nextRedraw(): Instant? = redraws().singleOrNull()?.let { Instant.ofEpochMilli(it.triggerAtMs) }

    private fun nextDay(): Instant {
        val today = LocalDateTime.now().minusHours(4).toLocalDate()
        return today.plusDays(1).atTime(4, 0).atZone(ZoneId.systemDefault()).toInstant()
    }

    // Taps

    @Test
    fun `a tap on a usual says so at once, and asks the app to log it`() {
        storeToday("Tea", "Milk")
        val id = addWidget()
        val before = System.currentTimeMillis()
        tap(id, "Log Milk, 1 cup")
        val after = System.currentTimeMillis()

        assertTrue("${words(id)}", "Saving…" in words(id))
        val link = asked.single()
        assertEquals("everybit://widget/log", link.buildUpon().clearQuery().build().toString())
        assertEquals(setOf("code", "at"), link.queryParameterNames)
        assertEquals("Milk-code", link.getQueryParameter("code"))
        // The entry gets the time of the tap, also when Dart runs only later.
        assertTrue(link.getQueryParameter("at")!!.toLong() in before..after)
    }

    @Test
    fun `a tap on Undo says so, and asks the app to remove that entry`() {
        storeToday("Tea")
        val until = Instant.now().plusSeconds(30).toEpochMilli()
        store("note", """{"text":"Logged Tea","undo":"entry-7","until":$until}""")
        val id = addWidget()
        tap(id, "Undo")
        assertEquals("everybit://widget/undo?entry=entry-7", asked.single().toString())
        assertTrue("Removing…" in words(id))
        assertFalse("Undo" in words(id))
    }

    @Test
    fun `odd characters reach the app as they were`() {
        for (code in listOf("a b&at=1", "50%+1", "ä#?")) {
            send(EverybitWidget.ACTION_LOG, Uri.fromParts("tap", code, null))
            assertEquals(code, asked.last().getQueryParameter("code"))
        }
    }

    @Test
    fun `a shaky double tap logs once, and a tap half a second later logs again`() {
        val water = Uri.fromParts("tap", "water", null)
        val coffee = Uri.fromParts("tap", "coffee", null)
        send(EverybitWidget.ACTION_LOG, water)
        ShadowSystemClock.advanceBy(499, TimeUnit.MILLISECONDS)
        send(EverybitWidget.ACTION_LOG, water)
        assertEquals(1, asked.size)
        send(EverybitWidget.ACTION_LOG, coffee)
        assertEquals("another button counts by itself", 2, asked.size)
        ShadowSystemClock.advanceBy(1, TimeUnit.MILLISECONDS)
        send(EverybitWidget.ACTION_LOG, water)
        assertEquals(3, asked.size)
    }

    @Test
    fun `a tap that names nothing does nothing`() {
        storeToday("Tea")
        val id = addWidget()
        val before = words(id)
        send(EverybitWidget.ACTION_LOG)
        send(EverybitWidget.ACTION_UNDO)
        send("com.example.OTHER", Uri.fromParts("tap", "Tea-code", null))
        assertEquals(emptyList<Uri>(), asked)
        assertEquals(before, words(id))
        assertNull(stored("note"))
    }

    // Drawing

    @Test
    fun `every widget is drawn, and again at 04_00`() {
        storeToday("Tea")
        val ids = List(2) { addWidget() }
        for (id in ids) assertTrue("${words(id)}", "Tea" in words(id))
        assertEquals(nextDay(), nextRedraw())
        assertEquals("one alarm serves them all", 1, redraws().size)
        assertEquals("it doesn't wake the phone", AlarmManager.RTC, redraws().single().type)
    }

    @Test
    fun `a tap without an answer is drawn again as a warning, and then as nothing`() {
        storeToday("Tea")
        val id = addWidget()
        tap(id, "Log Tea, 1 cup")
        val tapped = JSONObject(stored("note")!!)
        assertEquals(tapped.getLong("late"), nextRedraw()!!.toEpochMilli())

        // Twenty seconds later the alarm goes off.
        fun later(seconds: Long) = store("note", JSONObject(stored("note")!!).apply {
            for (k in listOf("late", "until")) put(k, getLong(k) - seconds * 1000)
        }.toString())
        fun ring() {
            shadowOf(app).clearBroadcastIntents()
            redraws().single().operation!!.send()
            EverybitWidget().receive(shadowOf(app).broadcastIntents.single())
        }
        later(20)
        ring()
        assertTrue("${words(id)}", words(id).any { "This is taking a while" in it })
        assertEquals(tapped.getLong("until") - 20_000, nextRedraw()!!.toEpochMilli())

        later(580)
        ring()
        assertTrue("${words(id)}", words(id).none { "This is taking a while" in it })
        assertEquals(nextDay(), nextRedraw())
    }

    @Test
    fun `a new clock, a new zone, a new size and new numbers draw it again`() {
        val id = addWidget()
        assertEquals(listOf("Tap to open Everybit"), words(id))
        val draws = listOf(
            { send(Intent.ACTION_TIME_CHANGED) },
            { send(Intent.ACTION_TIMEZONE_CHANGED) },
            { EverybitWidget().onAppWidgetOptionsChanged(app, manager, id, Bundle()) },
            // What home_widget sends when the app calls updateWidget.
            { EverybitWidget().receive(Intent(AppWidgetManager.ACTION_APPWIDGET_UPDATE).putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, intArrayOf(id))) },
        )
        for ((i, draw) in draws.withIndex()) {
            storeToday("Tea $i")
            assertFalse("Tea $i" in words(id))
            draw()
            assertTrue("Tea $i" in words(id))
        }
    }

    @Test
    fun `yesterday's numbers are not shown as today's`() {
        store(
            "content",
            """{"day":"${LocalDate.now().minusDays(3)}","buttons":[],"numbers":[{"label":"Water","value":"750 ml","empty":"0 ml"}]}""",
        )
        val words = words(addWidget())
        assertTrue("$words", words.any { "0 ml" in it } && words.none { "750 ml" in it })
    }

    @Test
    fun `without a widget, nothing is drawn or set for later`() {
        send(Intent.ACTION_TIME_CHANGED)
        assertEquals(0, redraws().size)
    }

    // The first and the last widget

    @Test
    fun `the first widget asks for numbers, but only once the app has been opened`() {
        EverybitWidget().onEnabled(app)
        assertEquals("the app never ran, so there is nothing to ask", emptyList<Uri>(), asked)

        // What HomeWidget.registerInteractivityCallback leaves behind.
        app.getSharedPreferences("InternalHomeWidgetPreferences", Context.MODE_PRIVATE)
            .edit().putLong("callbackDispatcherHandle", 42).commit()
        EverybitWidget().onEnabled(app)
        assertEquals(listOf("everybit://widget/refresh"), asked.map { it.toString() })
    }

    @Test
    fun `with the last widget, everything it knew goes, and no alarm stays`() {
        storeToday("Tea")
        val id = addWidget()
        tap(id, "Log Tea, 1 cup")
        assertNotNull(stored("content"))
        assertNotNull(stored("note"))
        assertNotNull(nextRedraw())

        send(AppWidgetManager.ACTION_APPWIDGET_DISABLED)
        assertNull(stored("content"))
        assertNull(stored("note"))
        assertEquals(0, redraws().size)
    }

    private companion object {
        var startedAt = 0L
    }
}
