package com.sapieonic.everybit

import android.content.res.AssetManager
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterJNI
import io.flutter.embedding.engine.dart.PlatformMessageHandler
import io.flutter.embedding.engine.loader.FlutterLoader
import io.flutter.plugin.common.MethodCall
import java.nio.ByteBuffer
import org.junit.rules.ExternalResource
import org.mockito.ArgumentMatchers.any
import org.mockito.ArgumentMatchers.anyInt
import org.mockito.ArgumentMatchers.anyLong
import org.mockito.ArgumentMatchers.anyString
import org.mockito.Mockito.doAnswer
import org.mockito.Mockito.mock
import org.mockito.Mockito.`when`
import org.robolectric.Shadows.shadowOf

/**
 * Flutter's own Android code, with nothing below it. The part that runs Dart
 * exists only for phones.
 */
class FakeFlutter : ExternalResource() {
    /** A function in Dart that was started, by name. */
    data class Started(val library: String?, val function: String)

    /** One engine, seen from below. */
    class Engine {
        val jni: FlutterJNI = mock(FlutterJNI::class.java)
        val started = ArrayList<Started>()

        /** All that was sent to Dart, by channel. */
        val sent = ArrayList<Pair<String, ByteBuffer?>>()
        var isRunning = false
            private set
        private var handler: PlatformMessageHandler? = null
        private val waiting = HashMap<Int, DartSide.Answer>()

        init {
            `when`(jni.isAttached).thenAnswer { isRunning }
            doAnswer { isRunning = true }.`when`(jni).attachToNative()
            doAnswer { isRunning = false }.`when`(jni).detachFromNativeAndReleaseResources()
            doAnswer { handler = it.getArgument(0); null }.`when`(jni).setPlatformMessageHandler(any())
            doAnswer { started += Started(it.getArgument(2), it.getArgument(1)); null }.`when`(jni)
                .runBundleAndSnapshotFromLibrary(any(), anyString(), any(), any(AssetManager::class.java), any(), anyLong())
            doAnswer { sent += it.getArgument<String>(0) to it.getArgument<ByteBuffer>(1); null }.`when`(jni)
                .dispatchPlatformMessage(anyString(), any(), anyInt(), anyInt())
            doAnswer { waiting.remove(it.getArgument<Int>(0))!!.take(it.getArgument(1)); null }.`when`(jni)
                .invokePlatformMessageResponseCallback(anyInt(), any(), anyInt())
            doAnswer { waiting.remove(it.getArgument<Int>(0))!!.take(null); null }.`when`(jni)
                .invokePlatformMessageEmptyResponseCallback(anyInt())
        }

        /** Calls [method] as Dart does, and waits for what follows at once. */
        fun call(channel: String, method: String, arguments: Any? = null): DartSide.Answer {
            val answer = DartSide.Answer()
            val id = ++calls
            waiting[id] = answer
            val message = DartSide.CODEC.encodeMethodCall(MethodCall(method, arguments)).apply { rewind() }
            handler!!.handleMessageFromDart(channel, message, id, 0)
            shadowOf(Looper.getMainLooper()).idle()
            return answer
        }

        private var calls = 0
    }

    val engines = ArrayList<Engine>()

    override fun before() {
        val loader = mock(FlutterLoader::class.java)
        `when`(loader.findAppBundlePath()).thenReturn("flutter_assets")
        `when`(loader.initialized()).thenReturn(true)
        `when`(loader.automaticallyRegisterPlugins()).thenReturn(true)
        val factory = object : FlutterJNI.Factory() {
            override fun provideFlutterJNI(): FlutterJNI = Engine().also { engines += it }.jni
        }
        FlutterInjector.setInstance(
            FlutterInjector.Builder().setFlutterLoader(loader).setFlutterJNIFactory(factory).build(),
        )
    }

    override fun after() = FlutterInjector.reset()
}
