package com.verseles.codewalk

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.speech.tts.Voice
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

/**
 * Read aloud with the device's own voice (#554), over Android's
 * `TextToSpeech`. Only voices that synthesize without the network are
 * offered, so the text never leaves the device. Dart sends the message
 * already split into sentences; each is queued with its own utterance id so
 * Dart learns the sentence reached and Resume continues from it.
 */
object SpeechBridge : MethodChannel.MethodCallHandler {
    const val CHANNEL_NAME = "com.verseles.codewalk/v2-speech"

    private val mainHandler = Handler(Looper.getMainLooper())
    private var appContext: Context? = null
    private var owner: Context? = null
    private var channel: MethodChannel? = null
    private var tts: TextToSpeech? = null
    private var ready = false
    private var initToken = 0
    private val pendingInit = mutableListOf<MethodChannel.Result>()
    // Bumped by every speak and stop, so callbacks of an older reading are dropped.
    private var session = 0
    private var pendingSpeak: MethodChannel.Result? = null
    private var lastIndex = 0
    // Whether the current reading was heard at all.
    private var begun = false

    fun attach(context: Context, methodChannel: MethodChannel) {
        owner = context
        appContext = context.applicationContext
        channel = methodChannel
        methodChannel.setMethodCallHandler(this)
    }

    fun detach(leaving: Context) {
        if (owner !== leaving) return
        owner = null
        session++
        initToken++
        finishSpeak("stopped")
        tts?.stop()
        tts?.shutdown()
        tts = null
        ready = false
        completeInit(false)
        channel?.setMethodCallHandler(null)
        channel = null
        appContext = null
    }

    fun stopFromService() {
        mainHandler.post {
            session++
            tts?.stop()
            finishSpeak("stopped")
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "init" -> init(result)
            "voices" -> withEngine(result) { result.success(offlineVoices(it)) }
            "openSettings" -> result.success(openSettings())
            "speak" -> withEngine(result) { speak(it, call, result) }
            "stop" -> {
                session++
                tts?.stop()
                finishSpeak("stopped")
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun openSettings(): Boolean {
        val context = appContext ?: return false
        for (action in listOf("com.android.settings.TTS_SETTINGS", "android.settings.TTS_SETTINGS")) {
            try {
                context.startActivity(Intent(action).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return true
            } catch (_: ActivityNotFoundException) {
                // Try the vendor/AOSP spelling next, then generic settings.
            }
        }
        return try {
            context.startActivity(Intent(Settings.ACTION_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }

    private fun init(result: MethodChannel.Result) {
        if (ready) return result.success(true)
        pendingInit.add(result)
        if (tts != null) return
        val context = appContext ?: return completeInit(false)
        val token = ++initToken
        tts = TextToSpeech(context) { status ->
            mainHandler.post {
                if (token != initToken) return@post
                val ok = status == TextToSpeech.SUCCESS
                if (ok) tts?.setOnUtteranceProgressListener(listener) else {
                    tts?.shutdown()
                    tts = null
                }
                completeInit(ok)
            }
        }
        mainHandler.postDelayed({
            if (token != initToken || ready) return@postDelayed
            initToken++
            tts?.shutdown()
            tts = null
            completeInit(false)
        }, 10_000)
    }

    private fun completeInit(ok: Boolean) {
        ready = ok
        val waiting = pendingInit.toList()
        pendingInit.clear()
        waiting.forEach { it.success(ok) }
    }

    private inline fun withEngine(result: MethodChannel.Result, block: (TextToSpeech) -> Unit) {
        val engine = tts
        if (!ready || engine == null) {
            result.error("unavailable", "TextToSpeech is not ready", null)
            return
        }
        block(engine)
    }

    private fun isOffline(voice: Voice): Boolean =
        !voice.isNetworkConnectionRequired &&
            !voice.features.contains(TextToSpeech.Engine.KEY_FEATURE_NETWORK_SYNTHESIS)

    private fun usable(voice: Voice): Boolean =
        isOffline(voice) &&
            !voice.features.contains(TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED)

    private fun offlineVoices(engine: TextToSpeech): List<Map<String, String>> =
        (engine.voices ?: emptySet())
            .filter { usable(it) }
            .sortedBy { it.name }
            .map { mapOf("id" to it.name, "label" to it.name, "locale" to it.locale.toLanguageTag()) }

    private fun speak(engine: TextToSpeech, call: MethodCall, result: MethodChannel.Result) {
        val sentences = (call.argument<List<String>>("sentences") ?: emptyList())
        val from = call.argument<Int>("from") ?: 0
        val rate = call.argument<Double>("rate") ?: 1.0
        val pitch = call.argument<Double>("pitch") ?: 1.0
        val voiceId = call.argument<String>("voice")
        val language = call.argument<String>("language")

        session++
        engine.stop()
        finishSpeak("stopped")

        val installed = (engine.voices ?: emptySet()).filter { usable(it) }.sortedBy { it.name }
        val chosen = installed.firstOrNull { it.name == voiceId }
            ?: language?.let { tag ->
                val locale = Locale.forLanguageTag(tag)
                installed.filter { it.locale.language == locale.language }
                    .minByOrNull { if (it.locale == locale) 0 else 1 }
            }
            ?: installed.firstOrNull()
        if (chosen == null) {
            // Never fall back to a network voice: the promise is that the text stays here.
            result.error("noVoice", "No offline voice", null)
            return
        }
        if (engine.setVoice(chosen) != TextToSpeech.SUCCESS || engine.voice?.let { usable(it) } != true) {
            result.error("noVoice", "The selected offline voice is unavailable", null)
            return
        }
        engine.setSpeechRate(rate.toFloat())
        engine.setPitch(pitch.toFloat())

        if (from >= sentences.size) return result.success(mapOf("ended" to true, "index" to sentences.size))
        pendingSpeak = result
        lastIndex = from
        begun = false
        val id = session
        for (index in from until sentences.size) {
            val params = Bundle()
            val status = engine.speak(sentences[index], TextToSpeech.QUEUE_ADD, params, "$id:$index:${sentences.size}")
            if (status != TextToSpeech.SUCCESS) {
                engine.stop()
                finishError("speak", "TextToSpeech.speak failed")
                return
            }
        }
        // An engine that takes the text and never speaks would hold the
        // reading, and every later one, for good (#667).
        mainHandler.postDelayed({
            if (id != session || begun || pendingSpeak !== result) return@postDelayed
            session++
            engine.stop()
            finishError("speak", "TextToSpeech never started")
        }, 15_000)
    }

    private val listener = object : UtteranceProgressListener() {
        override fun onStart(utteranceId: String?) {
            val (id, index, _) = parse(utteranceId) ?: return
            mainHandler.post {
                if (id != session) return@post
                begun = true
                lastIndex = index
            }
        }

        override fun onDone(utteranceId: String?) {
            val (id, index, total) = parse(utteranceId) ?: return
            mainHandler.post {
                if (id == session && index == total - 1) finishSpeak("ended", total)
            }
        }

        @Deprecated("Deprecated in Java")
        override fun onError(utteranceId: String?) = onError(utteranceId, TextToSpeech.ERROR)

        override fun onError(utteranceId: String?, errorCode: Int) {
            val (id, _, _) = parse(utteranceId) ?: return
            mainHandler.post {
                if (id != session) return@post
                tts?.stop()
                finishError(if (errorCode == TextToSpeech.ERROR_NETWORK) "network" else "speak", "TTS error $errorCode")
            }
        }
    }

    private fun parse(utteranceId: String?): Triple<Int, Int, Int>? {
        val parts = utteranceId?.split(':') ?: return null
        if (parts.size != 3) return null
        return Triple(parts[0].toIntOrNull() ?: return null, parts[1].toIntOrNull() ?: return null, parts[2].toIntOrNull() ?: return null)
    }

    // Completes the pending speak with the sentence it stopped at, so Dart resumes there.
    private fun finishSpeak(reason: String, index: Int = lastIndex) {
        val result = pendingSpeak ?: return
        pendingSpeak = null
        result.success(mapOf("ended" to (reason == "ended"), "index" to index))
    }

    private fun finishError(code: String, message: String) {
        val result = pendingSpeak ?: return
        pendingSpeak = null
        result.error(code, message, lastIndex)
    }
}
