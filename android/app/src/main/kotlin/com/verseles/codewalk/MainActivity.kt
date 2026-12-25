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

    private var pairingChannel: MethodChannel? = null
    private val pendingPairing = ArrayDeque<Pair<Int, String>>()
    private var pairingSequence = 0

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Defense in depth: the Application cure already ran, but an
        // edge-case process could theoretically reach here first.
        CodeWalkApplication.curePoisonedLargeCachePreferences(this)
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
        ApkInstallBridge.attach(
            this,
            MethodChannel(
                flutterEngine.dartExecutor.binaryMessenger,
                ApkInstallBridge.CHANNEL_NAME,
            ),
        )
        SpeechBridge.attach(
            this,
            MethodChannel(
                flutterEngine.dartExecutor.binaryMessenger,
                SpeechBridge.CHANNEL_NAME,
            ),
        )
        SpeechFocusBridge.attach(
            this,
            MethodChannel(
                flutterEngine.dartExecutor.binaryMessenger,
                SpeechFocusBridge.CHANNEL_NAME,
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
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        CodeWalkPushService.appStopped(flutterEngine)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onResume() {
        super.onResume()
        ApkInstallBridge.onActivityResume(this)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (ApkInstallBridge.onActivityResult(requestCode)) {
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
        if (ApkInstallBridge.onRequestPermissionsResult(requestCode)) {
            return
        }
        if (DrivingBridge.onRequestPermissionsResult(this, requestCode, grantResults)) {
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onDestroy() {
        ApkInstallBridge.detach(this)
        SpeechBridge.detach(this)
        SpeechFocusBridge.detach(this)
        VoiceModeBridge.detach(this)
        DrivingBridge.detach(this)
        FileSaveBridge.detach(this)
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
