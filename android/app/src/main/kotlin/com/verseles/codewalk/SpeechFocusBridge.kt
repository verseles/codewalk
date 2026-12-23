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
 * The device's sound while a message is read in the car and voice mode
 * (#667): other audio lowers meanwhile, a call refuses it, and Dart learns
 * when another app takes it. One owner for both voices: the audio player
 * and the device's engine ask for none of their own then.
 */
object SpeechFocusBridge : MethodChannel.MethodCallHandler {
    const val CHANNEL_NAME = "com.verseles.codewalk/v2-speech-focus"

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
            AudioManager.AUDIOFOCUS_LOSS,
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT,
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> if (held) {
                held = false
                if (change == AudioManager.AUDIOFOCUS_LOSS) release()
                channel?.invokeMethod("lost", null)
            }
        }
    }

    // Built once, on API 26+. Speech pauses instead of being lowered under a
    // spoken direction, which the system reports only when asked to.
    private val request: AudioFocusRequest? by lazy {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return@lazy null
        AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build(),
            )
            .setWillPauseWhenDucked(true)
            .setOnAudioFocusChangeListener(listener, Handler(Looper.getMainLooper()))
            .build()
    }

    private fun take(): Boolean {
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
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK,
            )
        }
        held = answer == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        if (held) requested = true
        return held
    }

    private fun release() {
        held = false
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
