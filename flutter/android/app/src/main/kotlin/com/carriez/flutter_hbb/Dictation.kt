package com.carriez.flutter_hbb

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Speech to text for the mic button, with the phone's own speech service. It keeps
 * listening from one sentence to the next until stop(), or until nothing is said twice in
 * a row, so the microphone is never left open. Main thread only.
 */
object Dictation : RecognitionListener {
    private const val TAG = "Dictation"
    private const val MAX_SILENT = 2
    private const val MAX_BUSY = 3
    private const val STOP_WAIT_MS = 2000L

    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var recognizer: SpeechRecognizer? = null
    private var wanted = false
    private var heard = ""
    private var silent = 0
    private var busy = 0

    fun attach(context: Context, messenger: BinaryMessenger) {
        val app = context.applicationContext
        channel = MethodChannel(messenger, "phone_dictation").also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> result.success(start(app))
                    "stop" -> { stop(); result.success(null) }
                    "cancel" -> { finish(typeHeard = false); result.success(null) }
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun start(context: Context): Boolean {
        if (recognizer != null) finish(typeHeard = false)
        if (!SpeechRecognizer.isRecognitionAvailable(context)) return false
        recognizer = SpeechRecognizer.createSpeechRecognizer(context).also {
            it.setRecognitionListener(this)
        }
        wanted = true
        silent = 0
        busy = 0
        listen()
        return true
    }

    private fun listen() {
        heard = ""
        recognizer?.startListening(
            Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                .putExtra(
                    RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                    RecognizerIntent.LANGUAGE_MODEL_FREE_FORM
                )
                .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
        )
    }

    private fun listenAgain(delayMs: Long) {
        main.postDelayed({ if (wanted) listen() }, delayMs)
    }

    /** Stops listening; what was said so far still arrives. */
    private fun stop() {
        if (recognizer == null) return
        wanted = false
        main.removeCallbacksAndMessages(null)
        recognizer?.stopListening()
        main.postDelayed({ finish(typeHeard = true) }, STOP_WAIT_MS)
    }

    private fun finish(typeHeard: Boolean) {
        wanted = false
        main.removeCallbacksAndMessages(null)
        recognizer?.destroy()
        recognizer = null
        if (typeHeard) deliver(heard)
        heard = ""
        channel?.invokeMethod("stopped", null)
    }

    private fun deliver(text: String) {
        heard = ""
        if (text.isNotBlank()) channel?.invokeMethod("text", text.trim())
    }

    private fun best(results: Bundle?): String =
        results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull() ?: ""

    override fun onPartialResults(partialResults: Bundle?) {
        val text = best(partialResults)
        if (text.isBlank()) return
        heard = text
        channel?.invokeMethod("partial", text)
    }

    override fun onResults(results: Bundle?) {
        if (recognizer == null) return
        silent = 0
        busy = 0
        deliver(best(results).ifBlank { heard })
        if (wanted) listenAgain(50) else finish(typeHeard = false)
    }

    override fun onError(error: Int) {
        if (recognizer == null) return
        val saidSomething = heard.isNotBlank()
        deliver(heard)
        if (!wanted) {
            finish(typeHeard = false)
            return
        }
        when (error) {
            SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> {
                silent = if (saidSomething) 0 else silent + 1
                if (silent < MAX_SILENT) listenAgain(50) else finish(typeHeard = false)
            }
            SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> {
                busy += 1
                if (busy <= MAX_BUSY) listenAgain(300) else fail(error)
            }
            else -> fail(error)
        }
    }

    private fun fail(error: Int) {
        Log.w(TAG, "speech service error $error")
        finish(typeHeard = false)
        channel?.invokeMethod("error", error)
    }

    override fun onReadyForSpeech(params: Bundle?) {
        channel?.invokeMethod("ready", null)
    }

    override fun onRmsChanged(rmsdB: Float) {
        channel?.invokeMethod("level", rmsdB.toDouble())
    }

    override fun onBeginningOfSpeech() {}
    override fun onBufferReceived(buffer: ByteArray?) {}
    override fun onEndOfSpeech() {}
    override fun onEvent(eventType: Int, params: Bundle?) {}
}
