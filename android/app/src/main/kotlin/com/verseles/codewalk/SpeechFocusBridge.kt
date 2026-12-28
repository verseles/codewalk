package com.verseles.codewalk

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * The device's audio focus for CodeWalk's speech and card audio (#667, #756).
 * Two instances share [active] so the app never holds two conflicting focus
 * requests at once: car/voice mode uses transient may-duck focus, while
 * ordinary playback and read aloud use lasting [AudioManager.AUDIOFOCUS_GAIN].
 */
class SpeechFocusBridge(private val lasting: Boolean) : MethodChannel.MethodCallHandler {
    companion object {
        const val SPEECH_CHANNEL_NAME = "com.verseles.codewalk/v2-speech-focus"
        const val PLAYBACK_CHANNEL_NAME = "com.verseles.codewalk/v2-playback-focus"

        private var active: SpeechFocusBridge? = null

        fun releaseAll() {
            active?.release()
        }
    }

    private var owner: Context? = null
    private var channel: MethodChannel? = null
    private var audio: AudioManager? = null

    // Whether the focus is ours now; a passing interruption clears it while
    // the request stays with the system, which gives it back afterwards.
    private var held = false
    private var requested = false

    fun attach(context: Context, methodChannel: MethodChannel) {
        owner = context
        audio = context.applicationContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        channel = methodChannel
        methodChannel.setMethodCallHandler(this)
    }

    fun detach(leaving: Context) {
        if (owner !== leaving) return
        release()
        owner = null
        audio = null
        channel?.setMethodCallHandler(null)
        channel = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "take" -> result.success(take())
            "release" -> {
                release()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private val listener = AudioManager.OnAudioFocusChangeListener { change ->
        when (change) {
            AudioManager.AUDIOFOCUS_GAIN -> if (requested && !held) {
                held = true
                channel?.invokeMethod("regained", null)
            }
            AudioManager.AUDIOFOCUS_LOSS -> if (requested) {
                held = false
                release()
                channel?.invokeMethod("lost", mapOf("transient" to false))
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> if (held) {
                held = false
                channel?.invokeMethod("lost", mapOf("transient" to true))
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> {
                // Lasting media focus ducks naturally on Android; only car/voice
                // speech asked to pause under spoken directions.
                if (!lasting && held) {
                    held = false
                    channel?.invokeMethod("lost", mapOf("transient" to true))
                }
            }
        }
    }

    // Built once, on API 26+. Car/voice speech pauses instead of being lowered
    // under a spoken direction, which the system reports only when asked to.
    private val request: AudioFocusRequest? by lazy {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return@lazy null
        val gain = if (lasting) {
            AudioManager.AUDIOFOCUS_GAIN
        } else {
            AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK
        }
        AudioFocusRequest.Builder(gain)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build(),
            )
            .apply {
                if (!lasting) setWillPauseWhenDucked(true)
            }
            .setOnAudioFocusChangeListener(listener, Handler(Looper.getMainLooper()))
            .build()
    }

    private fun take(): Boolean {
        val currentActive = active
        if (currentActive != null && currentActive !== this) {
            currentActive.release()
        }
        if (held) return true
        val manager = audio ?: return false
        val current = request
        val answer = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && current != null) {
            manager.requestAudioFocus(current)
        } else {
            @Suppress("DEPRECATION")
            manager.requestAudioFocus(
                listener,
                AudioManager.STREAM_MUSIC,
                if (lasting) AudioManager.AUDIOFOCUS_GAIN else AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK,
            )
        }
        held = answer == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        if (held) {
            requested = true
            active = this
        }
        return held
    }

    private fun release() {
        held = false
        if (active === this) active = null
        if (!requested) return
        requested = false
        val manager = audio ?: return
        val current = request
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && current != null) {
            manager.abandonAudioFocusRequest(current)
        } else {
            @Suppress("DEPRECATION")
            manager.abandonAudioFocus(listener)
        }
    }
}
