package com.verseles.codewalk

import android.app.KeyguardManager
import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.RenderMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    // A/B for release-only frame-presentation stall (theme/task/progress
    // freeze): TextureView composes inside the Activity window instead of a
    // dedicated SurfaceView/BLAST queue. Revert to default (surface) by
    // deleting this override if it regresses.
    override fun getRenderMode(): RenderMode = RenderMode.texture

    private val speechFocusBridge = SpeechFocusBridge(lasting = false)
    private val playbackFocusBridge = SpeechFocusBridge(lasting = true)
    private var pairingChannel: MethodChannel? = null
    private val pendingPairing = ArrayDeque<Pair<Int, String>>()
    private var pairingSequence = 0

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Defense in depth: the Application cure already ran, but an
        // edge-case process could theoretically reach here first.
        CodeWalkApplication.curePoisonedLargeCachePreferences(this)
        IncomingFilesBridge.listen(findViewById(FLUTTER_VIEW_ID))
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        CodeWalkPushService.appStarted(flutterEngine)
        capturePairingIntent(intent)
        pairingChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "com.verseles.codewalk/v2-pairing").also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getPending" -> result.success(pendingPairing.firstOrNull()?.let {
                        mapOf("id" to it.first, "uri" to it.second)
                    })
                    "ack" -> {
                        val id = (call.arguments as? Number)?.toInt()
                        pendingPairing.removeAll { it.first == id }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        // An answer from a notification is sent only on an unlocked device
        // (#691).
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.verseles.codewalk/v2-device-lock",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "locked" -> result.success(
                    (getSystemService(KEYGUARD_SERVICE) as? KeyguardManager)
                        ?.isDeviceLocked ?: true,
                )
                else -> result.notImplemented()
            }
        }
        AppUpdates.attach(this, flutterEngine.dartExecutor.binaryMessenger)
        SpeechBridge.attach(
            this,
            MethodChannel(
                flutterEngine.dartExecutor.binaryMessenger,
                SpeechBridge.CHANNEL_NAME,
            ),
        )
        speechFocusBridge.attach(
            this,
            MethodChannel(
                flutterEngine.dartExecutor.binaryMessenger,
                SpeechFocusBridge.SPEECH_CHANNEL_NAME,
            ),
        )
        playbackFocusBridge.attach(
            this,
            MethodChannel(
                flutterEngine.dartExecutor.binaryMessenger,
                SpeechFocusBridge.PLAYBACK_CHANNEL_NAME,
            ),
        )
        VoiceModeBridge.attach(
            this,
            MethodChannel(
                flutterEngine.dartExecutor.binaryMessenger,
                VoiceModeBridge.CHANNEL_NAME,
            ),
        )
        DrivingBridge.attach(
            this,
            MethodChannel(
                flutterEngine.dartExecutor.binaryMessenger,
                DrivingBridge.CHANNEL_NAME,
            ),
        )
        FileSaveBridge.attach(
            this,
            MethodChannel(
                flutterEngine.dartExecutor.binaryMessenger,
                FileSaveBridge.CHANNEL_NAME,
            ),
        )
        MediaControlsBridge.attach(
            this,
            MethodChannel(
                flutterEngine.dartExecutor.binaryMessenger,
                MediaControlsBridge.CHANNEL_NAME,
            ),
        )
        IncomingFilesBridge.attach(
            this,
            MethodChannel(
                flutterEngine.dartExecutor.binaryMessenger,
                IncomingFilesBridge.CHANNEL_NAME,
            ),
        )
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        CodeWalkPushService.appStopped(flutterEngine)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onResume() {
        super.onResume()
        AppUpdates.onResume(this)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (AppUpdates.onActivityResult(requestCode)) {
            return
        }
        if (FileSaveBridge.onActivityResult(this, requestCode, resultCode, data)) {
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (AppUpdates.onRequestPermissionsResult(requestCode)) {
            return
        }
        if (DrivingBridge.onRequestPermissionsResult(this, requestCode, grantResults)) {
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onDestroy() {
        MediaControlsBridge.detach(this)
        AppUpdates.detach(this)
        SpeechBridge.detach(this)
        speechFocusBridge.detach(this)
        playbackFocusBridge.detach(this)
        VoiceModeBridge.detach(this)
        DrivingBridge.detach(this)
        FileSaveBridge.detach(this)
        IncomingFilesBridge.detach(this)
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        capturePairingIntent(intent)
        pairingChannel?.invokeMethod("pending", null)
    }

    override fun getInitialRoute(): String = "/"

    private fun capturePairingIntent(incoming: Intent?) {
        val uri = incoming?.data ?: return
        if (uri.scheme != "codewalk" || uri.host != "pair") return
        val raw = uri.toString()
        if (raw.length > 4096 || pendingPairing.size >= 4) return
        pendingPairing.addLast(Pair(++pairingSequence, raw))
        incoming.data = null
    }
}
