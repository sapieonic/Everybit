package com.sapieonic.everybit

import android.app.Application
import android.content.BroadcastReceiver
import android.content.Intent
import android.os.SystemClock
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import es.antonborri.home_widget.HomeWidgetPlugin
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodCodec
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.TimeZone
import org.junit.rules.ExternalResource
import org.robolectric.RuntimeEnvironment

val app: Application get() = RuntimeEnvironment.getApplication()

/** A file of the project, from its top folder. Gradle runs the tests in android/app. */
fun projectFile(path: String) = File("../..", path).also { check(it.exists()) { "No $path" } }

/** Runs each test in the time zone [id], and leaves the computer's own as it was. */
class InZone(private val id: String) : ExternalResource() {
    private val before = TimeZone.getDefault()
    override fun before() = move(id)
    override fun after() = TimeZone.setDefault(before)

    fun move(to: String) = TimeZone.setDefault(TimeZone.getTimeZone(to))
}

/** Leaves what lib/platform/home_screen.dart would leave for the widget. */
fun store(name: String, json: String) =
    check(HomeWidgetPlugin.getData(app).edit().putString(name, json).commit())

fun stored(name: String): String? = HomeWidgetPlugin.getData(app).getString(name, null)

/** All that is on the screen below this, in the order it is drawn, without what is hidden. */
fun View.shown(): List<View> =
    if (visibility != View.VISIBLE) {
        emptyList()
    } else {
        listOf(this) + ((this as? ViewGroup)?.let { g -> (0 until g.childCount).flatMap { g.getChildAt(it).shown() } }.orEmpty())
    }

/** The words on the screen. */
fun View.words(): List<String> =
    shown().filterIsInstance<TextView>().map { it.text.toString() }.filter { it.isNotEmpty() }

/** The other end of the app's method channels: what the Dart side would send and hear. */
class DartSide : BinaryMessenger {
    private val handlers = HashMap<String, BinaryMessenger.BinaryMessageHandler>()

    /** What the app sent without being asked, such as the progress of a download. */
    val heard = ArrayList<Pair<String, ByteBuffer?>>()

    val channels: Set<String> get() = handlers.keys

    override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) {
        if (handler == null) handlers.remove(channel) else handlers[channel] = handler
    }

    override fun send(channel: String, message: ByteBuffer?) = send(channel, message, null)

    override fun send(channel: String, message: ByteBuffer?, callback: BinaryMessenger.BinaryReply?) {
        heard += channel to message?.also { it.rewind() }
    }

    /** Calls [method] as Dart does. */
    fun call(channel: String, method: String, arguments: Any? = null): Answer {
        val answer = Answer()
        val message = CODEC.encodeMethodCall(MethodCall(method, arguments)).apply { rewind() }
        checkNotNull(handlers[channel]) { "Nobody listens to $channel" }.onMessage(message, answer::take)
        return answer
    }

    /** What the app answered. [times] must be one: Flutter crashes on a second answer. */
    class Answer {
        var times = 0
            private set
        private var bytes: ByteBuffer? = null

        fun take(reply: ByteBuffer?) {
            times++
            bytes = reply?.apply { rewind() }
        }

        /** Dart then throws MissingPluginException. */
        val isUnknownMethod: Boolean get() = times == 1 && bytes == null

        val value: Any?
            get() {
                check(times == 1) { "Answered $times times" }
                return CODEC.decodeEnvelope(checkNotNull(bytes) { "Not a method it knows" }.apply { rewind() })
            }

        /** The code of the PlatformException that Dart throws. */
        val error: String
            get() {
                check(times == 1) { "Answered $times times" }
                val answer = checkNotNull(bytes) { "Not a method it knows" }.apply { rewind() }.order(ByteOrder.nativeOrder())
                check(answer.get().toInt() == 1) { "Answered with $value" }
                return Reader.read(answer) as String
            }
    }

    private object Reader : StandardMessageCodec() {
        fun read(from: ByteBuffer): Any? = readValue(from)
    }

    companion object {
        val CODEC: MethodCodec = StandardMethodCodec.INSTANCE
    }
}

/**
 * Sets the phone's clock to the computer's. Everybit reads the computer's, but
 * Robolectric notes by its own when a notification came.
 */
fun setPhoneClock(secondsAgo: Long = 0) {
    SystemClock.setCurrentTimeMillis(System.currentTimeMillis() - secondsAgo * 1000)
}

/** Runs a receiver as Android does for a broadcast. */
fun BroadcastReceiver.receive(intent: Intent) = onReceive(app, intent)
