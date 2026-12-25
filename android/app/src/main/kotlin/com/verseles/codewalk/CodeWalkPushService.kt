package com.verseles.codewalk

import android.content.Context
import io.flutter.embedding.engine.FlutterEngine
import org.unifiedpush.android.connector.data.PushMessage
import org.unifiedpush.flutter.connector.Plugin
import org.unifiedpush.flutter.connector.UnifiedPushService

/**
 * Receives pushes (#688). The plugin's service starts an engine only in a
 * process that never had one, so a message would be lost once the app was
 * swiped away while its process lives on. This one starts it whenever neither
 * the app nor an earlier message has one.
 */
class CodeWalkPushService : UnifiedPushService() {
    override fun onCreate() {
        ensureEngine()
        super.onCreate()
    }

    /** The service outlives the app it was started beside. */
    private fun ensureEngine() {
        if (Plugin.count > 0 && apps.isEmpty() && background == null) getEngine(this)
    }

    override fun onMessage(message: PushMessage, instance: String) {
        ensureEngine()
        super.onMessage(message, instance)
    }

    override fun getEngine(context: Context): FlutterEngine =
        background ?: super.getEngine(context.applicationContext)
            .also { background = it }

    companion object {
        private var background: FlutterEngine? = null
        /** One activity may start before the last one is gone. */
        private val apps = mutableSetOf<FlutterEngine>()

        /** The app has its own engine now, which takes over. */
        fun appStarted(engine: FlutterEngine) {
            apps.add(engine)
            background?.destroy()
            background = null
        }

        fun appStopped(engine: FlutterEngine) {
            apps.remove(engine)
        }
    }
}
