package com.sapieonic.everybit

import android.content.pm.PackageInfo
import android.os.Looper
import com.google.mlkit.genai.common.GenAiException
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf

/** As far as it goes without Google's AI service, which exists only on some phones. */
@RunWith(RobolectricTestRunner::class)
class PhoneAiTest {
    private val calls = "everybit/phone_ai"
    private val downloads = "everybit/phone_ai/download"
    private val dart = DartSide()
    private val ai = PhoneAi(app, dart)

    private val question = mapOf("prompt" to "Which topic?", "maxOutputTokens" to 16, "seed" to 1)

    private fun later(seconds: Long) = shadowOf(Looper.getMainLooper()).idleFor(seconds, TimeUnit.SECONDS)

    @Test
    fun `on a phone without the AI, it says so to all that is asked`() {
        assertEquals("unsupported", dart.call(calls, "status").value)
        assertEquals("unsupported", dart.call(calls, "generate", question).error)
        assertEquals("and it isn't busy with the first", "unsupported", dart.call(calls, "generate", question).error)

        assertNull(dart.call(downloads, "listen").value)
        val (first, end) = dart.heard.filter { it.first == downloads }.map { it.second }
        val failure = DartSide.Answer().apply { take(first) }
        assertEquals("unsupported", failure.error)
        assertNull("the stream ends", end)
    }

    @Test
    fun `a question without its parts is refused, and the next one is still heard`() {
        for (key in question.keys) {
            assertEquals("without $key", "error", dart.call(calls, "generate", question - key).error)
        }
        assertEquals("error", dart.call(calls, "generate").error)
        assertEquals("unsupported", dart.call(calls, "generate", question).error)
    }

    @Test
    fun `cancelling is fine when nothing runs`() {
        assertNull(dart.call(calls, "cancel").value)
        assertNull(dart.call(downloads, "listen").value)
        assertNull(dart.call(downloads, "cancel").value)
    }

    @Test
    fun `it answers nothing else`() {
        assertTrue(dart.call(calls, "delete").isUnknownMethod)
    }

    @Test
    fun `once closed, it listens to nothing`() {
        assertEquals(setOf(calls, downloads), dart.channels)
        ai.close()
        assertEquals(emptySet<String>(), dart.channels)
        ai.close()
    }

    /**
     * The AI's service is there. Its answers reach the app only when the phone's
     * main thread runs on, which is what `later` does.
     */
    private fun installAi() = shadowOf(app.packageManager)
        .installPackage(PackageInfo().apply { packageName = "com.google.android.aicore" })

    @Test
    fun `one question at a time, and each gets exactly one answer`() {
        installAi()
        val first = dart.call(calls, "generate", question)
        assertEquals("still at it", 0, first.times)
        assertEquals("busy", dart.call(calls, "generate", question).error)

        assertNull(dart.call(calls, "cancel").value)
        later(0)
        assertEquals("cancelled", first.error)
        val second = dart.call(calls, "generate", question)
        assertEquals("free again", 0, second.times)
        ai.close()
        later(0)
        assertEquals("nothing stays without an answer", "cancelled", second.error)
        later(100)
        assertEquals(listOf(1, 1), listOf(first.times, second.times))
    }

    /** The code that Dart gets for an exception. Private, as nothing else needs it. */
    private fun code(e: Exception) = Class.forName("com.sapieonic.everybit.PhoneAiKt")
        .getDeclaredMethod("codeOf", Exception::class.java).apply { isAccessible = true }.invoke(null, e) as String

    @Test
    fun `Dart knows every reason that can come back`() {
        val source = projectFile("lib/platform/phone_ai.dart").readText()
        fun names(enum: String) = Regex("""enum $enum \{(.*?)\n?\}""", RegexOption.DOT_MATCHES_ALL).find(source)!!.groupValues[1]
            .lines().map { it.substringBefore("//") }.joinToString(" ").split(",").map { it.trim() }.filter { it.isNotEmpty() }.toSet()
        val problems = names("PhoneAiProblem")
        assertTrue("$problems", "failed" in problems && problems.size > 5)

        val all = GenAiException.ErrorCode::class.java.fields.associate { it.name to it.getInt(null) }
        val codes = all.mapValues { (_, code) -> code(GenAiException(null, code)) }
        assertEquals("unknown to Dart", emptyMap<String, String>(), codes.filterValues { it !in problems })
        assertEquals("busy", codes["BUSY"])
        assertEquals("unsupported", codes["NOT_AVAILABLE"])
        assertEquals("needsUpdate", codes["NEEDS_SYSTEM_UPDATE"])
        assertEquals("cancelled", codes["CANCELLED"])
        assertEquals("failed", codes["UNKNOWN"])
        assertEquals("failed", code(IllegalStateException()))

        val kotlin = projectFile("android/app/src/main/kotlin/com/sapieonic/everybit/PhoneAi.kt").readText()
        val thrown = Regex("""Problem\("(\w+)"\)|result\.error\("(\w+)"""").findAll(kotlin).map { it.groupValues[1] + it.groupValues[2] }.toSet()
        assertEquals("unknown to Dart", emptySet<String>(), thrown - problems)
        // The first also goes by the name of a status.
        val statuses = Regex("""FeatureStatus\.\w+ -> "(\w+)"|else -> "(unsupported)"""").findAll(kotlin).map { it.groupValues[1] + it.groupValues[2] }.toSet()
        assertEquals(names("PhoneAiStatus"), statuses)
    }
}
