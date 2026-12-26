package com.sapieonic.everybit

import android.content.Context
import android.content.pm.PackageManager
import com.google.mlkit.common.MlKit
import com.google.mlkit.genai.common.DownloadStatus
import com.google.mlkit.genai.common.FeatureStatus
import com.google.mlkit.genai.common.GenAiException
import com.google.mlkit.genai.common.GenAiException.ErrorCode
import com.google.mlkit.genai.prompt.Candidate.FinishReason
import com.google.mlkit.genai.prompt.GenerateContentRequest
import com.google.mlkit.genai.prompt.Generation
import com.google.mlkit.genai.prompt.TextPart
import com.google.mlkit.genai.prompt.generateContentRequest
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Lets lib/platform/phone_ai.dart use Gemini Nano, the small AI model that is
 * part of Android on some phones. The model runs in Android's own AICore
 * service. That service, not Everybit, downloads the model.
 *
 * On a phone without AICore, nothing here touches Google's library.
 */
class PhoneAi(context: Context, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val app = context.applicationContext
    private val calls = MethodChannel(messenger, "everybit/phone_ai")
    private val downloads = EventChannel(messenger, "everybit/phone_ai/download")
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var nano: Nano? = null
    private var answering: Job? = null
    private var downloading: Job? = null

    init {
        calls.setMethodCallHandler(this)
        downloads.setStreamHandler(this)
    }

    fun close() {
        calls.setMethodCallHandler(null)
        downloads.setStreamHandler(null)
        scope.cancel()
        nano?.close()
        nano = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> scope.launch {
                reply(result) { nano()?.status() ?: "unsupported" }
            }
            "generate" -> {
                if (answering?.isActive == true) {
                    return result.error("busy", null, null)
                }
                val prompt = call.argument<String>("prompt")!!
                val maxOutput = call.argument<Int>("maxOutputTokens")!!
                val seed = call.argument<Int>("seed")!!
                answering = scope.launch {
                    reply(result) {
                        (nano() ?: throw Problem("unsupported"))
                            .generate(prompt, maxOutput, seed)
                    }
                }
            }
            "cancel" -> {
                answering?.cancel()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        downloading?.cancel()
        downloading = scope.launch {
            try {
                (nano() ?: throw Problem("unsupported")).download { events.success(it) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                events.error(codeOf(e), e.message, null)
            } catch (e: LinkageError) {
                events.error("failed", e.message, null)
            }
            events.endOfStream()
        }
    }

    /** Only stops listening. Android may well carry on with the download. */
    override fun onCancel(arguments: Any?) {
        downloading?.cancel()
        downloading = null
    }

    /** Answers every call exactly once, also when it fails or is cancelled. */
    private suspend fun reply(result: MethodChannel.Result, work: suspend () -> String) {
        try {
            result.success(work())
        } catch (e: CancellationException) {
            result.error("cancelled", null, null)
            throw e
        } catch (e: Exception) {
            result.error(codeOf(e), e.message, null)
        } catch (e: LinkageError) {
            result.error("failed", e.message, null)
        }
    }

    /** Null when this phone has no AICore, so the library is left alone. */
    private fun nano(): Nano? {
        nano?.let { return it }
        try {
            app.packageManager.getPackageInfo("com.google.android.aicore", 0)
        } catch (_: PackageManager.NameNotFoundException) {
            return null
        }
        return Nano(app).also { nano = it }
    }
}

/** A failure that the Dart side knows by [code]. */
private class Problem(val code: String) : Exception(code)

private fun codeOf(e: Exception): String = when (e) {
    is Problem -> e.code
    is GenAiException -> when (e.errorCode) {
        ErrorCode.NOT_AVAILABLE,
        ErrorCode.NOT_SUPPORTED,
        ErrorCode.FEATURE_NOT_FOUND -> "unsupported"
        ErrorCode.AICORE_INCOMPATIBLE,
        ErrorCode.NEEDS_SYSTEM_UPDATE -> "needsUpdate"
        ErrorCode.BUSY -> "busy"
        ErrorCode.PER_APP_BATTERY_USE_QUOTA_EXCEEDED -> "quota"
        ErrorCode.BACKGROUND_USE_BLOCKED -> "background"
        ErrorCode.REQUEST_TOO_LARGE -> "tooLong"
        // Google's guide: the phone's safety rules blocked the question or the
        // answer, or the answer came back broken. Never worth repeating as is.
        ErrorCode.REQUEST_PROCESSING_ERROR,
        ErrorCode.RESPONSE_PROCESSING_ERROR,
        ErrorCode.RESPONSE_GENERATION_ERROR -> "unsafe"
        ErrorCode.NOT_ENOUGH_DISK_SPACE -> "noSpace"
        ErrorCode.CANCELLED -> "cancelled"
        else -> "failed"
    }
    else -> "failed"
}

/** The only code that touches Google's library. */
private class Nano(app: Context) {
    init {
        prepare(app)
    }

    private val model = Generation.getClient()

    suspend fun status(): String {
        val status = withTimeoutOrNull(STATUS_TIMEOUT) { model.checkStatus() }
            ?: throw Problem("failed")
        return when (status) {
            FeatureStatus.AVAILABLE -> "available"
            FeatureStatus.DOWNLOADABLE -> "downloadable"
            FeatureStatus.DOWNLOADING -> "downloading"
            else -> "unsupported"
        }
    }

    suspend fun download(tell: (Map<String, Any>) -> Unit) {
        model.download().collect { status ->
            when (status) {
                is DownloadStatus.DownloadStarted ->
                    tell(mapOf("total" to status.bytesToDownload))
                is DownloadStatus.DownloadProgress ->
                    tell(mapOf("done" to status.totalBytesDownloaded))
                is DownloadStatus.DownloadFailed -> throw status.e
                is DownloadStatus.DownloadCompleted -> {}
            }
        }
    }

    suspend fun generate(prompt: String, maxOutput: Int, seedNumber: Int): String {
        val request = generateContentRequest(TextPart(prompt)) {
            temperature = 0.2f
            topK = 10
            seed = seedNumber
            maxOutputTokens = maxOutput
        }
        return withTimeoutOrNull(ANSWER_TIMEOUT) {
            if (!fits(request, maxOutput)) throw Problem("tooLong")
            val answer = model.generateContent(request).candidates.firstOrNull()
            when {
                answer == null || answer.text.isBlank() -> throw Problem("failed")
                answer.finishReason == FinishReason.MAX_TOKENS -> throw Problem("cutOff")
                else -> answer.text
            }
        } ?: throw Problem("failed")
    }

    /**
     * Whether the question and the answer fit in what the model can hold.
     * Older versions of AICore can't count, and then the model itself refuses
     * what is too long.
     */
    private suspend fun fits(
        request: GenerateContentRequest,
        maxOutput: Int,
    ): Boolean = try {
        model.countTokens(request).totalTokens + maxOutput <= model.getTokenLimit()
    } catch (e: GenAiException) {
        if (e.errorCode == ErrorCode.CANCELLED) throw e
        true
    }

    fun close() = model.close()

    private companion object {
        const val STATUS_TIMEOUT = 15_000L
        const val ANSWER_TIMEOUT = 90_000L
        var ready = false

        /**
         * The library normally starts itself each time the app opens, on every
         * phone. The manifest switches that off, so it is started here, once,
         * when Explain first needs it.
         */
        fun prepare(app: Context) {
            if (ready) return
            MlKit.initialize(app)
            ready = true
        }
    }
}
