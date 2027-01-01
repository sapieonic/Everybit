package com.sapieonic.everybit

import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.w3c.dom.Element

/**
 * The manifest of the release app, with all that its packages add to it. An
 * update of a package can bring a permission or an open door along. When a test
 * here fails after one, find out what it is for before you change the list.
 */
class ReleaseManifestTest {
    private val manifest = DocumentBuilderFactory.newInstance().newDocumentBuilder()
        .parse(File(checkNotNull(System.getProperty("releaseManifest")) { "Run this with Gradle" })).documentElement

    private val application = manifest.children("application").single()

    private fun Element.children(vararg tags: String): List<Element> =
        (0 until childNodes.length).map { childNodes.item(it) }.filterIsInstance<Element>()
            .filter { tags.isEmpty() || it.tagName in tags }

    private fun Element.get(name: String): String? = getAttribute("android:$name").ifEmpty { null }

    private val components = application.children("activity", "activity-alias", "receiver", "service", "provider")

    @Test
    fun `this is the real app, not a development build`() {
        assertEquals("com.sapieonic.everybit", manifest.getAttribute("package"))
        assertEquals("Everybit", application.get("label"))
        assertEquals("26", manifest.children("uses-sdk").single().get("minSdkVersion"))
        assertTrue(application.get("debuggable") != "true")
        assertTrue(components.none { it.get("name")!!.endsWith("TestHealthData") })
    }

    /**
     * INTERNET is for the food that you ask the AI service about. The permission
     * can't say so, as it is for the whole app. test/goes_online_test.dart checks
     * the Dart part, and the tests on Google's reports below check the packages.
     */
    @Test
    fun `it may go online, asks for nothing else new, and only reads health data`() {
        val asked = manifest.children().filter { it.tagName.startsWith("uses-permission") }.map { it.get("name")!! }
        val health = asked.filter { it.startsWith("android.permission.health.") }
        assertEquals(emptyList<String>(), health.filterNot { it.startsWith("android.permission.health.READ_") })
        assertEquals(
            setOf(
                "android.permission.INTERNET",
                "android.permission.SCHEDULE_EXACT_ALARM",
                "android.permission.USE_EXACT_ALARM",
                "android.permission.POST_NOTIFICATIONS",
                "android.permission.RECEIVE_BOOT_COMPLETED",
                "android.permission.VIBRATE",
                // The widget's work while the app is closed.
                "android.permission.WAKE_LOCK",
                "android.permission.FOREGROUND_SERVICE",
                // The AI on the phone.
                "com.google.android.apps.aicore.service.BIND_SERVICE",
                // Guards the app's own receivers.
                "com.sapieonic.everybit.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION",
            ),
            (asked - health.toSet()).toSet(),
        )
    }

    @Test
    fun `nothing is sent unlocked`() {
        // Dart doesn't look at this. food_ai.dart checks the address itself.
        assertEquals("false", application.get("usesCleartextTraffic"))
        assertEquals(null, application.get("networkSecurityConfig"))
    }

    @Test
    fun `Android backs nothing up`() {
        assertEquals("false", application.get("allowBackup"))
        assertEquals("false", application.get("fullBackupContent"))
        assertEquals("@xml/data_extraction_rules", application.get("dataExtractionRules"))
        val rules = DocumentBuilderFactory.newInstance().newDocumentBuilder()
            .parse(projectFile("android/app/src/main/res/xml/data_extraction_rules.xml")).documentElement
        for (way in listOf("cloud-backup", "device-transfer")) {
            val excluded = rules.children(way).single().children("exclude").map { it.getAttribute("domain") }
            assertEquals(way, setOf("root", "file", "database", "sharedpref", "external"), excluded.toSet())
        }
    }

    @Test
    fun `no part of Google's reporting is left, and its AI library doesn't start by itself`() {
        assertEquals(emptyList<String>(), components.map { it.get("name")!! }.filter { "datatransport" in it || "MlKitInitProvider" in it })
        // Found by name in its place, a library could still list one elsewhere.
        val everywhere = manifest.getElementsByTagName("*")
        val values = (0 until everywhere.length).map { everywhere.item(it) as Element }.flatMap { listOf(it.get("name"), it.get("value")) }
        assertEquals(emptyList<String?>(), values.filter { it != null && "datatransport" in it })
    }

    @Test
    fun `other apps can reach only what is meant for them`() {
        val open = components.filter { it.get("exported") == "true" }.associate { it.get("name")!!.substringAfterLast('.') to it.get("permission") }
        val forAll = open.filterValues { it == null }.keys
        assertEquals(
            setOf(
                "MainActivity",
                // Health Connect opens this on Android 13 and older.
                "HealthPrivacyActivity",
                // Part of Google's library for Health Connect, which talks to it.
                "HealthDataSdkService",
            ),
            forAll,
        )
        // Only Android itself, or adb, holds these.
        assertEquals(
            setOf(
                "android.permission.START_VIEW_PERMISSION_USAGE",
                "android.permission.BIND_REMOTEVIEWS",
                "android.permission.BIND_JOB_SERVICE",
                "android.permission.DUMP",
            ),
            open.values.filterNotNull().toSet(),
        )
        // Without the word, one with a filter is open on old versions, and stops the install on new ones.
        val unsaid = components.filter { it.get("exported") == null && it.children("intent-filter").isNotEmpty() }
        assertEquals(emptyList<String?>(), unsaid.map { it.get("name") })
    }

    @Test
    fun `the widget stays off the lock screen, where a tap would log without unlocking`() {
        val widget = DocumentBuilderFactory.newInstance().newDocumentBuilder()
            .parse(projectFile("android/app/src/main/res/xml/everybit_widget.xml")).documentElement
        assertEquals("home_screen|not_keyguard", widget.get("widgetCategory"))
    }

    @Test
    fun `everything that Android starts by name exists`() {
        val loader = javaClass.classLoader!!
        // Turned off, and without a class: a note for Google Play services, which
        // image_picker leaves to have the photo picker on Android 12 and older.
        val note = components.single { it.get("name") == "com.google.android.gms.metadata.ModuleDependencies" }
        assertEquals("false", note.get("enabled"))
        val names = (components - note).map { it.get("targetActivity") ?: it.get("name")!! } + application.get("appComponentFactory")!!
        val missing = names.filter { runCatching { Class.forName(it, false, loader) }.isFailure }
        assertEquals(emptyList<String>(), missing)
        for (own in listOf("EverybitWidget", "ReminderReceiver", "MainActivity", "HealthPrivacyActivity")) {
            assertNotNull(own, names.find { it == "com.sapieonic.everybit.$own" })
        }
    }
}
