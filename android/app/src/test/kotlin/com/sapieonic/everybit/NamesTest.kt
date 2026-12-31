package com.sapieonic.everybit

import android.app.Activity
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * Names that stand both here and in Dart. Nothing else notices when only one
 * side is renamed: a method then isn't found, or a stored value is never read.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [37])
class NamesTest {
    private val dartFiles = projectFile("lib").walk().filter { it.name.endsWith(".dart") }.toList()

    private fun dart(path: String) = projectFile("lib/$path").readText()

    private fun Regex.all(text: String) = findAll(text).map { it.groupValues[1] }.toSet()

    /** Everything that MainActivity listens to. */
    private val channels = DartSide().also { dart ->
        val activity = Robolectric.buildActivity(Activity::class.java).get()
        PhoneAi(activity, dart)
        HealthConnectSettings(activity).listen(dart)
        ReminderAlarms.listen(activity, dart)
    }

    @Test
    fun `both sides have the same channels`() {
        val named = Regex("""(?:Method|Event)Channel\(\s*'([^']+)'""")
        assertEquals(channels.channels, dartFiles.flatMap { named.all(it.readText()) }.toSet())
    }

    @Test
    fun `every method that Dart calls is known here`() {
        val ai = Regex("""_calls\.invokeMethod<\w+>\(\s*'(\w+)'""").all(dart("platform/phone_ai.dart"))
        assertEquals(setOf("status", "generate", "cancel"), ai)
        val alarms = dartFiles.flatMap { Regex("""\bask(?:<[^(]+>)?\(\s*'(\w+)'""").all(it.readText()) }.toSet() +
            Regex("""\.invokeMethod<void>\(\s*'(\w+)'""").all(dart("platform/reminder_background.dart"))
        assertEquals(setOf("setFor", "hours24", "lockScreenWords", "done"), alarms)
        val health = Regex("""_settings\.invokeMethod<\w+>\(\s*'(\w+)'""").all(dart("platform/health_source.dart"))
        assertEquals(setOf("openSettings"), health)

        for ((channel, methods) in mapOf("everybit/phone_ai" to ai, ReminderAlarms.CHANNEL to alarms, "everybit/health_connect" to health)) {
            for (m in methods) assertFalse("$channel $m", channels.call(channel, m).isUnknownMethod)
        }
    }

    @Test
    fun `the widget is known by its name, and reads what Dart stores`() {
        val source = dart("platform/home_screen.dart")
        assertTrue("_widget = '${EverybitWidget::class.java.name}'" in source)

        // Dart's own names, filled as Dart would.
        val content = Regex("""_content = '(\w+)'""").find(source)!!.groupValues[1]
        val note = Regex("""_note = '(\w+)'""").find(source)!!.groupValues[1]
        val fields = Regex("""'(\w+)':""").all(dart("domain/home_screen.dart"))
        assertEquals(
            setOf("day", "buttons", "title", "detail", "code", "numbers", "label", "value", "empty", "synced", "text", "undo", "problem", "until"),
            fields,
        )
        store(content, """{"day":"2000-01-01","buttons":[],"numbers":[]}""")
        store(note, """{"text":"Hello","until":${Long.MAX_VALUE}}""")
        val state = WidgetState.read(app)
        assertEquals(0, state.content!!.buttons.size)
        assertEquals("Hello", state.note!!.text)
    }

    @Test
    fun `a day starts at the same hour on both sides`() {
        val hour = Regex("""dayStartHour = (\d+)""").find(dart("domain/day.dart"))!!.groupValues[1].toInt()
        val redraw = WidgetState.read(app).redrawAt.atZone(java.time.ZoneId.systemDefault())
        assertEquals(hour, redraw.hour)
    }

    @Test
    fun `Dart knows every link and request of the widget`() {
        val source = dart("domain/home_screen.dart")
        for (link in listOf("everybit://open/today", "everybit://open/add")) assertTrue(link, "'$link'" in source)
        val views = projectFile("android/app/src/main/kotlin/com/sapieonic/everybit/WidgetViews.kt").readText()
        assertEquals("the links it opens", setOf("today", "add"), Regex("""open\("(\w+)"\)""").all(views))
        val widget = projectFile("android/app/src/main/kotlin/com/sapieonic/everybit/EverybitWidget.kt").readText()
        assertEquals(setOf("log", "undo", "refresh"), Regex("""ask\(context, "(\w+)"""").all(widget))
        assertEquals(setOf("log", "undo", "refresh"), Regex("""case '/(\w+)':""").all(source))
        assertEquals(setOf("at", "code", "entry"), Regex("""q\['(\w+)'\]""").all(source))
    }

    @Test
    fun `the function that rebuilds the reminders can be found by name`() {
        // ReminderReceiverTest checks that this is what the receiver starts.
        val source = dart("platform/reminder_background.dart")
        assertTrue(Regex("""@pragma\('vm:entry-point'\)\s+Future<void> rebuildReminders\(\)""").containsMatchIn(source))
    }

    @Test
    fun `LateEvening knows the evening reminder, and no other`() {
        val evening = dart("platform/evening_reminders.dart")
        assertTrue("_channelId = 'evening'" in evening)
        assertTrue("'stays': r.restOfDay.inMinutes" in evening)
        val medicines = Regex("""_channelId = '(\w+)'""").find(dart("platform/reminders.dart"))!!.groupValues[1]
        assertNotEquals("evening", medicines)
    }

    @Test
    fun `the icons that Dart names exist, and a release keeps them`() {
        val icons = dartFiles.flatMap { Regex("""'(ic_\w+)'""").all(it.readText()) }.toSet()
        assertEquals(setOf("ic_reminder", "ic_evening"), icons)
        val kept = projectFile("android/app/src/main/res/raw/keep_reminders.xml").readText()
        for (icon in icons) {
            assertNotEquals(icon, 0, app.resources.getIdentifier(icon, "drawable", app.packageName))
            assertTrue(icon, "@drawable/$icon" in kept)
        }
    }
}
