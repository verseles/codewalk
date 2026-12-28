package com.verseles.codewalk

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log

/**
 * Foreground-service lifetime holder for Android card audio and read aloud
 * (#756). It owns no player, no Flutter engine, and no MediaSession:
 * [MediaControlsBridge] builds the single notification and decides desired
 * state, while this service keeps the process eligible for background audio
 * and holds a bounded partial wake lock while preparing or playing.
 */
class MediaPlaybackService : Service() {
    enum class State { IDLE, STARTING, FOREGROUND, PAUSED_HELD }

    companion object {
        private const val TAG = "MediaPlaybackService"
        const val NOTIFICATION_ID = 0xC0DF
        const val CHANNEL_ID = "codewalk_media"
        const val PAUSE_EXPIRED_ACTION = "pause_expired"
        const val PAUSED_HOLD_MS = 600_000L
        private const val PAUSE_ALARM_REQUEST = 0xC0E0
        private const val PREPARING_WAKE_LOCK_MS = 10 * 60_000L
        private const val PLAYING_WAKE_LOCK_MS = 60 * 60_000L

        private val mainHandler = Handler(Looper.getMainLooper())

        @Volatile
        var state: State = State.IDLE
            private set

        @Volatile
        var desiredForeground: Boolean = false

        @Volatile
        var desiredPausedHold: Boolean = false

        @Volatile
        var desiredPreparing: Boolean = false

        @Volatile
        var desiredDetachOnStop: Boolean = false

        @Volatile
        var desiredNotification: Notification? = null

        @Volatile
        var activeToken: Int = 0

        @Volatile
        private var instance: MediaPlaybackService? = null

        fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val manager = context.getSystemService(NotificationManager::class.java) ?: return
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    "CodeWalk",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply { setShowBadge(false) },
            )
        }

        /**
         * Requests foreground promotion or updates the live foreground
         * service in place. Returns null when accepted or already running, or
         * an error reason (`notAllowed`, `security`, `failed`) if start threw.
         */
        @Volatile
        var currentPauseDeadlineMs: Long = 0L
            private set

        @Volatile
        private var pendingRestoreDeadlineMs: Long = 0L

        fun requestForeground(
            context: Context,
            token: Int,
            notification: Notification,
            preparing: Boolean,
            pausedHold: Boolean,
            restoreDeadlineMs: Long = 0L,
        ): String? {
            ensureChannel(context)
            activeToken = token
            desiredNotification = notification
            desiredForeground = true
            desiredPreparing = preparing
            desiredPausedHold = pausedHold
            desiredDetachOnStop = false
            pendingRestoreDeadlineMs = if (pausedHold) restoreDeadlineMs else 0L

            val live = instance
            if (live != null && (state == State.FOREGROUND || state == State.PAUSED_HELD)) {
                live.applyDesired(notification)
                return null
            }
            if (state == State.STARTING) {
                return null
            }

            state = State.STARTING
            val intent = Intent(context, MediaPlaybackService::class.java)
            return try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
                null
            } catch (error: RuntimeException) {
                state = State.IDLE
                desiredForeground = false
                desiredPausedHold = false
                desiredPreparing = false
                classifyFailure(error)
            }
        }

        /**
         * Leaves foreground state or cancels a pending start without calling
         * `stopService()`, preventing ForegroundServiceDidNotStartInTimeException
         * when a stop arrives before `onStartCommand()`.
         */
        fun requestStop(
            context: Context,
            detach: Boolean,
            pausedNotification: Notification? = null,
            reason: String? = null,
        ) {
            desiredForeground = false
            desiredPausedHold = false
            desiredPreparing = false
            desiredDetachOnStop = detach
            pendingStopReason = reason
            if (detach && pausedNotification != null) {
                desiredNotification = pausedNotification
            }
            val live = instance
            if (live != null && state != State.STARTING && state != State.IDLE) {
                live.demoteAndStop(detach, pausedNotification, startId = null, reason = reason)
                return
            }
            // If STARTING, onStartCommand() will promote synchronously first
            // and immediately demote/stop once it observes !desiredForeground.
            if (state == State.IDLE) {
                cancelPauseAlarm(context)
                currentPauseDeadlineMs = 0L
                val manager = context.getSystemService(NotificationManager::class.java)
                if (detach && pausedNotification != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    manager?.notify(NOTIFICATION_ID, pausedNotification)
                } else {
                    manager?.cancel(NOTIFICATION_ID)
                }
                if (reason != null) {
                    MediaControlsBridge.onServiceStopped(activeToken, reason)
                }
            }
        }

        private fun pauseAlarmIntent(context: Context): PendingIntent = PendingIntent.getBroadcast(
            context.applicationContext,
            PAUSE_ALARM_REQUEST,
            Intent(context.applicationContext, MediaActionReceiver::class.java)
                .putExtra(MediaControlsBridge.EXTRA_ACTION, PAUSE_EXPIRED_ACTION),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

        private fun schedulePauseAlarm(context: Context, deadlineMs: Long) {
            val manager = context.getSystemService(AlarmManager::class.java) ?: return
            val intent = pauseAlarmIntent(context)
            manager.cancel(intent)
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    manager.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, deadlineMs, intent)
                } else {
                    manager.set(AlarmManager.ELAPSED_REALTIME_WAKEUP, deadlineMs, intent)
                }
            } catch (_: RuntimeException) {
                // Handler timer and elapsed-realtime checks still enforce expiry.
            }
        }

        private fun cancelPauseAlarm(context: Context) {
            context.getSystemService(AlarmManager::class.java)?.cancel(pauseAlarmIntent(context))
        }

        @Volatile
        private var pendingStopReason: String? = null

        private fun classifyFailure(error: Throwable): String = when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                error is android.app.ForegroundServiceStartNotAllowedException -> "notAllowed"
            error is SecurityException -> "security"
            else -> "failed"
        }

        private fun fallbackNotification(context: Context): Notification {
            ensureChannel(context)
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
            }
            return builder
                .setSmallIcon(R.drawable.ic_stat_codewalk)
                .setContentTitle("CodeWalk")
                .setCategory(Notification.CATEGORY_TRANSPORT)
                .setVisibility(Notification.VISIBILITY_PRIVATE)
                .setOnlyAlertOnce(true)
                .setShowWhen(false)
                .setOngoing(true)
                .build()
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private var noisyRegistered = false
    private var pauseHoldDeadlineMs: Long = 0L
    private val pauseTimer: Runnable = object : Runnable {
        override fun run() {
            if (state == State.PAUSED_HELD) {
                val remaining = pauseHoldDeadlineMs - SystemClock.elapsedRealtime()
                if (remaining > 0L) {
                    mainHandler.postDelayed(this, remaining)
                } else {
                    MediaControlsBridge.onPauseHoldExpired(this@MediaPlaybackService)
                }
            }
        }
    }
    private val noisyReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY &&
                state == State.FOREGROUND &&
                !desiredPreparing
            ) {
                MediaControlsBridge.press("pause", activeToken)
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Promote unconditionally before inspecting desired state so rapid
        // stop-before-start sequences never trip ForegroundServiceDidNotStartInTimeException.
        val notification = desiredNotification ?: fallbackNotification(this)
        val failure = promote(notification)
        if (failure != null) {
            Log.w(TAG, "startForeground failed: $failure")
            state = State.IDLE
            desiredForeground = false
            desiredPausedHold = false
            desiredPreparing = false
            MediaControlsBridge.onServiceFailed(activeToken, failure)
            stopSelf(startId)
            return START_NOT_STICKY
        }

        instance = this
        if (!desiredForeground || intent == null) {
            demoteAndStop(desiredDetachOnStop, desiredNotification, startId, pendingStopReason)
            return START_NOT_STICKY
        }

        applyDesired(notification)
        MediaControlsBridge.onServiceForeground(activeToken)
        return START_NOT_STICKY
    }

    private fun promote(notification: Notification): String? = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        null
    } catch (error: RuntimeException) {
        classifyFailure(error)
    }

    private fun applyDesired(notification: Notification) {
        val manager = getSystemService(NotificationManager::class.java)
        manager?.notify(NOTIFICATION_ID, notification)
        if (desiredPausedHold) {
            val now = SystemClock.elapsedRealtime()
            val restored = pendingRestoreDeadlineMs
            pendingRestoreDeadlineMs = 0L
            val enteringPause = state != State.PAUSED_HELD || pauseHoldDeadlineMs == 0L
            if (restored > 0L) {
                pauseHoldDeadlineMs = restored
            } else if (enteringPause) {
                pauseHoldDeadlineMs = now + PAUSED_HOLD_MS
            }
            currentPauseDeadlineMs = pauseHoldDeadlineMs
            val remaining = pauseHoldDeadlineMs - now
            if (remaining <= 0L) {
                MediaControlsBridge.onPauseHoldExpired(this)
                return
            }
            state = State.PAUSED_HELD
            releaseWakeLock()
            unregisterNoisy()
            if (enteringPause || restored > 0L) {
                mainHandler.removeCallbacks(pauseTimer)
                mainHandler.postDelayed(pauseTimer, remaining)
                schedulePauseAlarm(this, pauseHoldDeadlineMs)
            }
        } else {
            pendingRestoreDeadlineMs = 0L
            state = State.FOREGROUND
            pauseHoldDeadlineMs = 0L
            currentPauseDeadlineMs = 0L
            mainHandler.removeCallbacks(pauseTimer)
            cancelPauseAlarm(this)
            acquireWakeLock(if (desiredPreparing) PREPARING_WAKE_LOCK_MS else PLAYING_WAKE_LOCK_MS)
            if (desiredPreparing) unregisterNoisy() else registerNoisy()
        }
    }

    private fun demoteAndStop(
        detach: Boolean,
        pausedNotification: Notification?,
        startId: Int?,
        reason: String? = null,
    ) {
        pauseHoldDeadlineMs = 0L
        currentPauseDeadlineMs = 0L
        pendingRestoreDeadlineMs = 0L
        pendingStopReason = null
        mainHandler.removeCallbacks(pauseTimer)
        cancelPauseAlarm(this)
        releaseWakeLock()
        unregisterNoisy()
        state = State.IDLE
        val keepPaused = detach && pausedNotification != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
        if (keepPaused) {
            stopForeground(STOP_FOREGROUND_DETACH)
            getSystemService(NotificationManager::class.java)?.notify(NOTIFICATION_ID, pausedNotification)
        } else {
            stopForeground(STOP_FOREGROUND_REMOVE)
            getSystemService(NotificationManager::class.java)?.cancel(NOTIFICATION_ID)
        }
        MediaControlsBridge.onServiceStopped(activeToken, reason)
        if (startId != null) stopSelf(startId) else stopSelf()
    }

    private fun acquireWakeLock(timeoutMs: Long) {
        releaseWakeLock()
        val power = getSystemService(PowerManager::class.java) ?: return
        val lock = wakeLock ?: power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "codewalk:media").also {
            it.setReferenceCounted(false)
            wakeLock = it
        }
        try {
            lock.acquire(timeoutMs)
        } catch (_: RuntimeException) {
            // Wake lock denial must not abort playback.
        }
    }

    private fun releaseWakeLock() {
        try {
            if (wakeLock?.isHeld == true) wakeLock?.release()
        } catch (_: RuntimeException) {
            // Already released by timeout.
        }
    }

    private fun registerNoisy() {
        if (noisyRegistered) return
        val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(noisyReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(noisyReceiver, filter)
        }
        noisyRegistered = true
    }

    private fun unregisterNoisy() {
        if (!noisyRegistered) return
        noisyRegistered = false
        try {
            unregisterReceiver(noisyReceiver)
        } catch (_: IllegalArgumentException) {
            // Already unregistered.
        }
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        MediaControlsBridge.onTaskRemoved(this)
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        pauseHoldDeadlineMs = 0L
        currentPauseDeadlineMs = 0L
        mainHandler.removeCallbacks(pauseTimer)
        cancelPauseAlarm(this)
        releaseWakeLock()
        unregisterNoisy()
        if (instance === this) {
            instance = null
            state = State.IDLE
        }
        super.onDestroy()
    }
}
