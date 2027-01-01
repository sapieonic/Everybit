package com.sapieonic.everybit

import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class WidgetStateTest {
    @get:Rule
    val zone = InZone("Europe/Berlin")

    /** The moment when a clock in the current zone shows [wall]. */
    private fun at(wall: String): Instant =
        LocalDateTime.parse(wall).atZone(ZoneId.systemDefault()).toInstant()

    private fun read(wall: String) = WidgetState.read(app, at(wall))

    /** What HomeScreenContent.encode in lib/domain/home_screen.dart writes. */
    private val monday = """
        {"day":"2026-03-09",
         "buttons":[{"title":"Water","detail":"250 ml","code":"a1"},
                    {"title":"Coffee","detail":"1 cup","code":"b2"}],
         "numbers":[{"label":"Water","value":"750 ml","empty":"–"},
                    {"label":"Coffee","value":"–","empty":"–"},
                    {"label":"Steps","value":"8,120"}],
         "synced":1773056400000}
    """

    private fun note(until: Instant, rest: String = "") =
        store("note", """{"text":"Logged Water"$rest,"until":${until.toEpochMilli()}}""")

    @Test
    fun `without anything stored it shows nothing, and looks again at the start of the next day`() {
        val state = read("2026-03-09T15:00")
        assertNull(state.content)
        assertNull(state.note)
        assertEquals(at("2026-03-10T04:00"), state.redrawAt)
    }

    @Test
    fun `it reads all that the app wrote`() {
        store("content", monday)
        val content = read("2026-03-09T15:00").content!!
        assertEquals(
            listOf("Water, 250 ml, a1", "Coffee, 1 cup, b2"),
            content.buttons.map { "${it.title}, ${it.detail}, ${it.code}" },
        )
        assertEquals(
            listOf("Water 750 ml false", "Coffee – true", "Steps 8,120 false"),
            content.numbers.map { "${it.label} ${it.value} ${it.isEmpty}" },
        )
        assertEquals(Instant.parse("2026-03-09T11:40:00Z"), content.syncedAt)
    }

    @Test
    fun `the numbers stay until 04_00, and are empty from then on`() {
        store("content", monday)
        val late = read("2026-03-10T03:59:59")
        assertEquals(listOf("750 ml", "–", "8,120"), late.content!!.numbers.map { it.value })
        assertEquals(at("2026-03-10T04:00"), late.redrawAt)

        val over = read("2026-03-10T04:00")
        // Steps have no empty value: nothing is known about them yet.
        assertEquals(listOf("Water –", "Coffee –"), over.content!!.numbers.map { "${it.label} ${it.value}" })
        assertTrue(over.content.numbers.all { it.isEmpty })
        assertEquals("the buttons stay", 2, over.content.buttons.size)
        assertEquals(at("2026-03-11T04:00"), over.redrawAt)
    }

    @Test
    fun `numbers of a later day are not today's either, after the clock went back`() {
        store("content", monday)
        assertEquals(listOf("–", "–"), read("2026-03-08T12:00").content!!.numbers.map { it.value })
    }

    @Test
    fun `it follows the phone into another time zone`() {
        store("content", monday)
        val now = at("2026-03-09T23:00")
        zone.move("Asia/Tokyo")
        // There it is 07:00 on the 10th.
        val state = WidgetState.read(app, now)
        assertEquals(listOf("–", "–"), state.content!!.numbers.map { it.value })
        assertEquals(at("2026-03-11T04:00"), state.redrawAt)
    }

    @Test
    fun `the next day starts at 04_00 on the clock, also when the clocks change that night`() {
        // Forward in Berlin on 29 March 2026 at 02:00, and back on 25 October at 03:00.
        assertEquals(Instant.parse("2026-03-29T02:00:00Z"), read("2026-03-28T22:00").redrawAt)
        assertEquals(Instant.parse("2026-10-25T03:00:00Z"), read("2026-10-24T22:00").redrawAt)
        // 03:30 on such a morning still belongs to the day before.
        assertEquals(Instant.parse("2026-03-29T02:00:00Z"), read("2026-03-29T03:30").redrawAt)
    }

    @Test
    fun `a message shows until its time is up, and is then forgotten`() {
        val now = at("2026-03-09T15:00")
        note(now.plusSeconds(30), ""","undo":"e1"""")
        val state = WidgetState.read(app, now.plusMillis(29_999))
        assertEquals("Logged Water", state.note!!.text)
        assertEquals("e1", state.note.undo)
        assertFalse(state.note.isProblem)
        assertEquals("drawn again without it", now.plusSeconds(30), state.redrawAt)

        assertNull(WidgetState.read(app, now.plusSeconds(30)).note)
        assertNull("nothing about it stays behind", stored("note"))
    }

    @Test
    fun `a message that outlives the day is drawn again when the day ends`() {
        note(at("2026-03-10T04:00:20"), ""","problem":true""")
        val state = read("2026-03-10T03:59:50")
        assertTrue(state.note!!.isProblem)
        assertNull(state.note.undo)
        assertEquals(at("2026-03-10T04:00"), state.redrawAt)
    }

    @Test
    fun `a message counts real time in the hour that comes twice`() {
        zone.move("Europe/Berlin")
        // 02:30 for the second time, an hour after the first.
        val now = Instant.parse("2026-10-25T01:30:00Z")
        note(now.plusSeconds(30))
        assertEquals(now.plusSeconds(30), WidgetState.read(app, now).redrawAt)
        assertNull("not shown for another hour", WidgetState.read(app, now.plusSeconds(30)).note)
    }

    @Test
    fun `a tap without an answer turns into a warning after 20 seconds, and goes after 10 minutes`() {
        val now = at("2026-03-09T15:00")
        WidgetState.waitFor(app, "Saving…", now)

        val waiting = WidgetState.read(app, now.plusMillis(19_999))
        assertEquals("Saving…", waiting.note!!.text)
        assertFalse(waiting.note.isProblem)
        assertNull("nothing to undo yet", waiting.note.undo)
        assertEquals(now.plusSeconds(20), waiting.redrawAt)

        val late = WidgetState.read(app, now.plusSeconds(20))
        assertEquals("This is taking a while. Open Everybit to check Today.", late.note!!.text)
        assertTrue(late.note.isProblem)
        assertEquals(now.plusSeconds(600), late.redrawAt)

        assertNull(WidgetState.read(app, now.plusSeconds(600)).note)
    }

    @Test
    fun `an answer replaces the waiting, and leaves the numbers alone`() {
        val now = at("2026-03-09T15:00")
        store("content", monday)
        WidgetState.waitFor(app, "Saving…", now)
        note(now.plusSeconds(30))
        val state = WidgetState.read(app, now.plusSeconds(25))
        assertEquals("Logged Water", state.note!!.text)
        assertFalse(state.note.isProblem)
        assertEquals("750 ml", state.content!!.numbers.first().value)
    }

    @Test
    fun `numbers it can't read count as none`() {
        for (
            bad in listOf(
                "", "null", "[]", "{", "{}", "nonsense",
                """{"day":"2026-03-09"}""",
                """{"day":"2026-03-09","buttons":[{"title":"Water"}],"numbers":[]}""",
                """{"day":"2026-03-09","buttons":[],"numbers":["Water"]}""",
                """{"day":"2026-03-09","buttons":[],"numbers":[],"synced":"yesterday"}""",
            )
        ) {
            store("content", bad)
            assertNull(bad, read("2026-03-09T15:00").content)
        }
    }

    @Test
    fun `a message it can't read shows nothing, and takes nothing else along`() {
        store("content", monday)
        for (
            bad in listOf(
                "", "null", "[]", "{", "{}", "nonsense",
                """{"text":"Logged Water"}""",
                """{"text":"Logged Water","until":"soon"}""",
                """{"until":99999999999999}""",
                """{"text":"Saving…","until":99999999999999,"late":"soon"}""",
            )
        ) {
            store("note", bad)
            val state = read("2026-03-09T15:00")
            assertNull(bad, state.note)
            assertNotNull(bad, state.content)
            assertEquals(bad, at("2026-03-10T04:00"), state.redrawAt)
        }
    }

    @Test
    fun `clearing leaves nothing of the numbers or the message`() {
        store("content", monday)
        WidgetState.waitFor(app, "Saving…")
        WidgetState.clear(app)
        assertNull(stored("content"))
        assertNull(stored("note"))
    }
}
