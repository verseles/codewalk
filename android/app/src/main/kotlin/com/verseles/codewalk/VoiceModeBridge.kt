package com.verseles.codewalk

import android.app.Activity
import android.view.WindowManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** What the car and voice mode (#667) asks of Android. */
object VoiceModeBridge : MethodChannel.MethodCallHandler {
    const val CHANNEL_NAME = "com.verseles.codewalk/v2-voice-mode"

    private var owner: Activity? = null
    private var channel: MethodChannel? = null

    // Kept across activities, since Dart asks only when it changes.
    private var awake = false

    fun attach(activity: Activity, methodChannel: MethodChannel) {
        owner = activity
        channel = methodChannel
        methodChannel.setMethodCallHandler(this)
        applyAwake()
    }

    fun detach(leaving: Activity) {
        if (owner !== leaving) return
        owner = null
        channel?.setMethodCallHandler(null)
        channel = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "keepAwake" -> {
                awake = call.arguments == true
                applyAwake()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun applyAwake() {
        val window = owner?.window ?: return
        if (awake) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }
}
