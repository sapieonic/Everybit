package com.sapieonic.everybit

import android.appwidget.AppWidgetManager
import android.content.Intent
import android.os.Bundle
import android.provider.Settings
import android.util.SizeF
import android.view.View
import android.view.View.MeasureSpec
import android.widget.FrameLayout
import android.widget.RemoteViews
import android.widget.TextView
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.util.ReflectionHelpers
import org.robolectric.util.ReflectionHelpers.ClassParameter

/** The widget as the home screen draws it. One dp is one pixel here. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE) // Measures text as a phone does.
class WidgetViewsTest {
    @get:Rule
    val zone = InZone("Europe/Berlin")

    private fun buttons(n: Int) =
        listOf("Water" to "250 ml", "Coffee" to "1 cup", "Long walk outside" to "30 min", "Mood" to "4")
            .take(n).mapIndexed { i, (title, detail) -> LogButton(title, detail, "code$i") }

    private fun numbers(n: Int) =
        listOf("Water" to "750 ml", "Coffee" to "–", "Mood" to "4", "Weight" to "72.5 kg", "Slept" to "7 h 14 min", "Steps" to "8,120")
            .take(n).map { (label, value) -> DayNumber(label, value, value == "–") }

    private fun state(buttons: Int, numbers: Int, note: Note? = null, syncedAt: Instant? = null) =
        WidgetState(WidgetState.Content(buttons(buttons), numbers(numbers), syncedAt), note, Instant.now())

    private val logged = Note("Logged Water, 250 ml", undo = "entry1", isProblem = false)
    private val saving = Note("Saving…", undo = null, isProblem = false)
    private val problem = Note("Not saved. Open Everybit and try again.", undo = null, isProblem = true)

    private fun RemoteViews.put(): View = apply(app, FrameLayout(app))

    private fun draw(state: WidgetState, width: Int, height: Int): View =
        WidgetViews(app, state).forSize(width.toFloat(), height.toFloat()).put().also { it.fill(width, height) }

    private fun View.fill(width: Int, height: Int) {
        measure(
            MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY),
            MeasureSpec.makeMeasureSpec(height, MeasureSpec.EXACTLY),
        )
        layout(0, 0, width, height)
    }

    /** All that takes a tap of its own, beside the background. */
    private fun View.targets() = shown().filter { it !== this && it.hasOnClickListeners() }

    /** What TalkBack reads out. */
    private fun View.spoken(): String =
        contentDescription?.toString() ?: shown().drop(if (this is TextView) 0 else 1)
            .joinToString(" ") { it.contentDescription?.toString() ?: (it as? TextView)?.text?.toString().orEmpty() }

    private fun View.target(spoken: String) = targets().single { it.spoken() == spoken }

    /** The only thing that a tap on this view sends off. */
    private fun View.tap(): Intent {
        shadowOf(app).clearBroadcastIntents()
        performClick()
        val opened = generateSequence { shadowOf(app).nextStartedActivity }.toList()
        return (shadowOf(app).broadcastIntents + opened).single()
    }

    private fun View.find(id: Int): View? = shown().find { it.id == id }

    /** From the top left corner of [root]. */
    private fun View.placeIn(root: View): android.graphics.Rect {
        val place = android.graphics.Rect(0, 0, width, height)
        (root as android.view.ViewGroup).offsetDescendantRectToMyCoords(this, place)
        return place
    }

    // What it shows

    @Test
    fun `before the app was ever opened, it asks for that`() {
        for (note in listOf(null, logged, saving, problem)) {
            for ((w, h) in listOf(110 to 48, 250 to 110, 400 to 400)) {
                val view = draw(WidgetState(null, note, Instant.now()), w, h)
                assertEquals(listOf(note?.text ?: "Tap to open Everybit"), view.words())
                assertEquals("everybit://open/today", view.tap().dataString)
            }
        }
    }

    @Test
    fun `the usual size shows the heading, a row of numbers, and the buttons`() {
        val view = draw(state(buttons = 4, numbers = 6), 320, 180)
        assertEquals(
            listOf(
                "Today", "Add", "Water", "750 ml", "Coffee", "–", "Mood", "4", //
                "Water", "250 ml", "Coffee", "1 cup", "Long walk outside", "30 min", "Mood", "4",
            ),
            view.words(),
        )
        assertEquals(listOf("Add", "Log Water, 250 ml", "Log Coffee, 1 cup", "Log Long walk outside, 30 min", "Log Mood, 4"), view.targets().map { it.spoken() })
    }

    @Test
    fun `a large one shows every number and every button`() {
        val view = draw(state(buttons = 4, numbers = 6), 400, 400)
        for (n in numbers(6)) assertTrue(n.label, view.words().containsAll(listOf(n.label, n.value)))
        assertEquals(4, view.targets().count { it.spoken().startsWith("Log ") })
    }

    @Test
    fun `TalkBack hears words in place of the dash`() {
        val view = draw(state(buttons = 1, numbers = 2), 320, 200)
        val values = view.shown().filter { it.id == R.id.widget_value }
        assertEquals(listOf(null, "Nothing yet"), values.map { it.contentDescription })
    }

    @Test
    fun `a flat one shows a line of numbers above one row of buttons`() {
        val view = draw(state(buttons = 4, numbers = 3), 400, 100)
        assertEquals("Water 750 ml · Coffee – · Mood 4", (view.find(R.id.widget_text) as TextView).text.toString())
        assertEquals(listOf("Log Water, 250 ml", "Log Coffee, 1 cup", "Log Long walk outside, 30 min", "Log Mood, 4", "Add"), view.targets().map { it.spoken() })
        val tops = view.targets().map { it.placeIn(view).top }
        assertEquals("one row", 1, tops.toSet().size)
    }

    @Test
    fun `the smallest one is a single button`() {
        assertEquals(listOf("Log Water, 250 ml"), draw(state(buttons = 4, numbers = 6), 110, 48).targets().map { it.spoken() })
        assertEquals("with nothing to log, it opens Add", "everybit://open/add", draw(state(buttons = 0, numbers = 6), 110, 48).targets().single().tap().dataString)
    }

    @Test
    fun `a tile without room for two lines names what it logs to TalkBack all the same`() {
        val view = draw(state(buttons = 1, numbers = 0), 250, 50)
        assertFalse("250 ml" in view.words())
        view.target("Log Water, 250 ml")
    }

    @Test
    fun `the picture in the list of widgets shows two usuals, and no numbers`() {
        // Android draws it like the widget, and refuses views that a widget can't have.
        val view = RemoteViews(app.packageName, R.layout.widget_preview).put()
        assertEquals(listOf("Today", "Add", "Water", "–", "Coffee", "–", "Water", "250 ml", "Coffee", "1 cup"), view.words())
    }

    // Messages

    @Test
    fun `a message with Undo takes the place of the heading or the line`() {
        val large = draw(state(2, 3, logged), 320, 200)
        assertTrue(logged.text in large.words())
        assertFalse("Today" in large.words())
        val flat = draw(state(2, 3, logged), 320, 100)
        assertEquals(logged.text, flat.words().first())
        for (view in listOf(large, flat)) {
            assertFalse("Add" in view.words())
            val undo = view.target("Undo").tap()
            assertEquals(EverybitWidget.ACTION_UNDO, undo.action)
            assertEquals("entry1", undo.data!!.schemeSpecificPart)
        }
    }

    @Test
    fun `where a message has no line of its own, the last button says it`() {
        val undo = draw(state(2, 3, logged), 250, 50).target("Undo. Logged Water, 250 ml")
        assertEquals("entry1", undo.tap().data!!.schemeSpecificPart)
        val wait = draw(state(2, 3, saving), 250, 50).target("Saving…")
        assertEquals("everybit://open/today", wait.tap().dataString)
        // In the smallest one, it is all there is.
        assertEquals(1, draw(state(2, 3, logged), 110, 48).targets().size)
    }

    @Test
    fun `a problem fills a small widget, and has the heading's place in a large one`() {
        val small = draw(state(4, 6, problem), 250, 80)
        assertEquals(listOf(problem.text), small.words())
        assertEquals("a tap opens the app", "everybit://open/today", small.tap().dataString)
        val large = draw(state(4, 6, problem), 320, 200)
        assertTrue(problem.text in large.words())
        assertEquals("the buttons stay", 4, large.targets().count { it.spoken().startsWith("Log ") })
    }

    // When Fitbit data last came

    @Test
    @Config(qualifiers = "en-rGB")
    fun `it says when Fitbit data last came in`() {
        fun line(at: Instant?) =
            (draw(state(2, 3, syncedAt = at), 320, 200).find(R.id.widget_synced) as TextView?)?.text?.toString()
        assertNull(line(null))
        assertEquals("synced 24 Dec", line(Instant.parse("2025-12-24T14:40:00Z")))
        assertEquals("by the phone's own zone", "synced 25 Dec", line(Instant.parse("2025-12-24T23:30:00Z")))

        val today = java.time.LocalDate.now().atTime(15, 40).atZone(java.time.ZoneId.systemDefault()).toInstant()
        Settings.System.putString(app.contentResolver, Settings.System.TIME_12_24, "24")
        assertEquals("synced 15:40", line(today))
        Settings.System.putString(app.contentResolver, Settings.System.TIME_12_24, "12")
        assertTrue(line(today), Regex("synced 3:40[ \\u202f][Pp][Mm]").matches(line(today)!!))
    }

    // Taps

    @Test
    fun `every button logs its own usual, Add opens Add, and the rest opens Today`() {
        val view = draw(state(buttons = 4, numbers = 6), 400, 300)
        for ((i, b) in buttons(4).withIndex()) {
            val sent = view.target("Log ${b.title}, ${b.detail}").tap()
            assertEquals(EverybitWidget.ACTION_LOG, sent.action)
            assertEquals("code$i", sent.data!!.schemeSpecificPart)
            assertEquals("only Everybit itself hears it", EverybitWidget::class.java.name, sent.component!!.className)
        }
        for ((what, link) in listOf(view.target("Add") to "add", view to "today")) {
            val sent = what.tap()
            assertEquals("everybit://open/$link", sent.dataString)
            assertEquals(HomeWidgetLaunchIntent.HOME_WIDGET_LAUNCH_ACTION, sent.action)
            assertEquals(MainActivity::class.java.name, sent.component!!.className)
        }
    }

    @Test
    fun `no other app can change what a tap does`() {
        draw(state(buttons = 4, numbers = 6, note = logged), 400, 300).run { (targets() + this).forEach { it.tap() } }
        draw(state(buttons = 4, numbers = 6), 400, 300).run { targets().forEach { it.tap() } }
        val made = org.robolectric.shadows.ShadowPendingIntent::class.java
            .getDeclaredField("createdIntents").apply { isAccessible = true }.get(null) as List<*>
        val all = made.map { (if (it is java.lang.ref.Reference<*>) it.get() else it) as android.app.PendingIntent }
        // Four usuals, Undo, Add and Today.
        assertEquals(7, all.size)
        for (p in all) assertTrue("${shadowOf(p).savedIntent}", shadowOf(p).isImmutable)
    }

    @Test
    fun `a code with odd characters comes back as it was`() {
        for (code in listOf("a b", "50%", "a#b?c=d&e", "ä–", "x:y/z")) {
            val state = WidgetState(WidgetState.Content(listOf(LogButton("Water", "1", code)), emptyList(), null), null, Instant.now())
            assertEquals(code, draw(state, 320, 200).target("Log Water, 1").tap().data!!.schemeSpecificPart)
        }
    }

    // Room

    /** Every mix of size, content and text size that a home screen could ask for. */
    private fun everyDrawing(check: (view: View, name: String, width: Int, height: Int, state: WidgetState) -> Unit) {
        for (font in listOf(1f, 1.6f)) {
            RuntimeEnvironment.setFontScale(font)
            for (note in listOf(null, saving, logged, problem)) {
                for ((b, n) in listOf(0 to 0, 0 to 6, 1 to 0, 2 to 3, 3 to 1, 4 to 6)) {
                    val state = state(b, n, note, Instant.now())
                    for (w in listOf(110, 130, 180, 250, 320, 420)) {
                        for (h in listOf(48, 70, 95, 110, 140, 200, 300, 420)) {
                            check(draw(state, w, h), "$w×$h, text ×$font, $b buttons, $n numbers, ${note?.text}", w, h, state)
                        }
                    }
                }
            }
        }
    }

    @Test
    fun `at every size, all buttons lie apart inside the widget, are easy to hit, and say what they do`() {
        everyDrawing { view, name, w, h, state ->
            val targets = view.targets()
            val places = targets.map { it.placeIn(view) }
            for (p in places) {
                assertTrue("$name: $p", p.left >= 0 && p.top >= 0 && p.right <= w && p.bottom <= h)
                // Only a widget of one row has no room for 48 dp.
                assertTrue("$name: $p is flat", p.height() >= minOf(48, h - 20))
                assertTrue("$name: $p is narrow", p.width() >= 48)
            }
            for ((i, p) in places.withIndex()) {
                for (q in places.drop(i + 1)) assertFalse("$name: $p over $q", android.graphics.Rect.intersects(p, q))
            }

            val spoken = targets.map { it.spoken() }
            assertTrue("$name: $spoken", spoken.none { it.isBlank() })
            assertEquals("$name: nothing is there twice", spoken.distinct(), spoken)
            assertTrue("$name: the rest opens the app", view.hasOnClickListeners())
            val note = state.note
            if (note == null) {
                assertTrue("$name: $spoken", spoken.isNotEmpty())
            } else {
                assertTrue("$name: the message is gone", (view.words() + spoken).any { note.text in it })
                assertEquals("$name: $spoken", note.undo != null, spoken.any { it.startsWith("Undo") })
            }
        }
    }

    @Test
    fun `drawn over an older one, it looks as if drawn anew`() {
        // Android keeps the views that are there when the layout is the same.
        val states = listOf(null, saving, logged, problem).flatMap { note ->
            listOf(state(4, 6, note, Instant.EPOCH), state(1, 0, note))
        }
        for ((w, h) in listOf(130 to 60, 320 to 300, 130 to 300)) {
            fun views(s: WidgetState) = WidgetViews(app, s).forSize(w.toFloat(), h.toFloat())
            fun look(v: View) = v.also { it.fill(w, h) }.shown().map { Triple(it.javaClass, (it as? TextView)?.text?.toString(), it.contentDescription) to it.placeIn(v) }
            for (new in states) {
                val fresh = look(views(new).put())
                for (old in states) {
                    if (views(old).layoutId != views(new).layoutId) continue
                    val view = views(old).put()
                    views(new).reapply(app, view)
                    assertEquals("$w×$h, ${old.note?.text} then ${new.note?.text}", fresh, look(view))
                }
            }
        }
    }

    // Which size

    private fun options(vararg all: Pair<String, Int>) = Bundle().apply { for ((k, v) in all) putInt(k, v) }

    private val upright = "Water 750 ml" // The flat one has a line of numbers.

    @Test
    fun `it has one drawing for upright and one for sideways`() {
        // As Android tells it: upright is narrow and tall, sideways wide and flat.
        val options = options(
            AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH to 130,
            AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT to 300,
            AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH to 400,
            AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT to 95,
        )
        val views = WidgetViews(app, state(4, 1)).forWidget(options)
        RuntimeEnvironment.setQualifiers("port")
        assertTrue("Today" in views.put().words())
        RuntimeEnvironment.setQualifiers("land")
        assertEquals(upright, views.put().words().first())
    }

    @Test
    fun `a home screen that tells no size, or none that makes sense, gets the usual one`() {
        val usual = WidgetViews(app, state(4, 6)).forSize(250f, 110f).put().words()
        for (
            options in listOf(
                Bundle(),
                options(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH to 0, AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT to -1),
            )
        ) {
            assertEquals(usual, WidgetViews(app, state(4, 6)).forWidget(options).put().words())
        }
    }

    @Test
    @Config(sdk = [31, 37])
    fun `from Android 12 on, it has a drawing for each size the home screen lists`() {
        fun views(vararg sizes: SizeF) = WidgetViews(app, state(4, 1)).forWidget(
            options(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH to 130).apply {
                putParcelableArrayList(AppWidgetManager.OPTION_APPWIDGET_SIZES, ArrayList(sizes.toList()))
            },
        )
        fun RemoteViews.at(size: SizeF) = ReflectionHelpers.callInstanceMethod<RemoteViews>(
            this,
            "getRemoteViewsToApply",
            ClassParameter.from(android.content.Context::class.java, app),
            ClassParameter.from(SizeF::class.java, size),
        ).put().words()

        val flat = SizeF(400f, 95f)
        val tall = SizeF(130f, 300f)
        val views = views(flat, tall)
        assertEquals(upright, views.at(flat).first())
        assertTrue("Today" in views.at(tall))

        // Android refuses more than 16, and none at all.
        views(*(1..20).map { SizeF(100f + it, 100f) }.toTypedArray()).put()
        assertTrue(views().put().words().isNotEmpty())
    }

    @Test
    fun `larger text counts as a smaller widget, and smaller text does not count`() {
        fun layout(font: Float): Int {
            RuntimeEnvironment.setFontScale(font)
            return WidgetViews(app, state(4, 6)).forSize(320f, 140f).layoutId
        }
        assertEquals(R.layout.widget_large, layout(1f))
        assertEquals(R.layout.widget_small, layout(1.5f))
        assertEquals(R.layout.widget_large, layout(0.85f))
    }
}
