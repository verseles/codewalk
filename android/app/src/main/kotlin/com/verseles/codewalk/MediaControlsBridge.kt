package com.verseles.codewalk

import android.app.Activity
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * The system's controls for the audio, read aloud, or video that plays
 * (#750, #756): a media session, for the lock screen, the shade and a
 * headset's button, and the single notification that [MediaPlaybackService]
 * promotes to foreground for audio and read aloud. It plays nothing and asks
 * for no sound: Dart owns playback and focus.
 */
object MediaControlsBridge : MethodChannel.MethodCallHandler {
    const val CHANNEL_NAME = "com.verseles.codewalk/v2-media-controls"
    const val EXTRA_ACTION = "action"
    const val EXTRA_TOKEN = "token"
    const val DISMISS = "dismiss"

    // Legacy notification tag from #750, cleared once on start/clear so an
    // upgrade never leaves a duplicate alongside the tag-less foreground ID.
    private const val LEGACY_TAG = "cw-media"
    private const val ID = MediaPlaybackService.NOTIFICATION_ID
    private const val PAUSED_EXPIRES_MS = 600_000L
    private const val REMOTE_PLAY_ACK_MS = 5_000L

    private val mainHandler = Handler(Looper.getMainLooper())

    private data class MediaSnapshot(
        val token: Int,
        val title: String,
        val stopLabel: String,
        val video: Boolean,
        val playing: Boolean,
        val preparing: Boolean,
        val canPlay: Boolean,
        val holdForeground: Boolean,
        val positionMs: Long,
        val durationMs: Long,
    ) {
        val wantsForeground: Boolean
            get() = !video && (playing || preparing || holdForeground)
    }

    private var owner: Activity? = null
    private var channel: MethodChannel? = null
    private var session: MediaSession? = null
    private var token = 0
    private var desired: MediaSnapshot? = null
    private var lastOpen: PendingIntent? = null

    // The paused one whose notification was swiped away: it is told again
    // every few minutes, and stays away until it plays.
    private var dismissed: Int? = null
    // Token whose paused foreground hold expired or was dismissed until the
    // user starts playing again.
    private var holdEndedToken: Int? = null
    private var pendingRemotePlayToken: Int? = null
    private var remotePlayDispatched = false
    private var remotePlayBefore: MediaSnapshot? = null
    private var remotePlaySavedDeadlineMs: Long = 0L
    private var remotePlaySavedHoldEndedToken: Int? = null
    private val remotePlayTimeout = Runnable {
        val pending = pendingRemotePlayToken ?: return@Runnable
        val before = remotePlayBefore
        val savedDeadline = remotePlaySavedDeadlineMs
        val savedHoldEnded = remotePlaySavedHoldEndedToken
        clearPendingRemotePlay()
        val ctx = owner?.applicationContext ?: return@Runnable
        if (before == null || desired?.token != pending) {
            MediaPlaybackService.requestStop(ctx, detach = false)
            return@Runnable
        }
        holdEndedToken = savedHoldEnded
        desired = before
        if (before.wantsForeground && holdEndedToken != pending && dismissed != pending) {
            if (savedDeadline > 0L && SystemClock.elapsedRealtime() >= savedDeadline) {
                onPauseHoldExpired(ctx)
                return@Runnable
            }
            val open = lastOpen ?: openIntent(ctx)
            val paused = buildNotification(ctx, session, open, before, ongoing = true)
            if (paused != null) {
                MediaPlaybackService.requestForeground(
                    ctx,
                    pending,
                    paused,
                    preparing = false,
                    pausedHold = true,
                    restoreDeadlineMs = savedDeadline,
                )
            }
        } else {
            val endReason = if (dismissed == pending) "dismissed" else "expired"
            holdEndedToken = pending
            val open = lastOpen ?: openIntent(ctx)
            val ordinary = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && dismissed != pending) {
                buildNotification(ctx, session, open, before, ongoing = false)
            } else {
                null
            }
            MediaPlaybackService.requestStop(
                ctx,
                detach = ordinary != null,
                pausedNotification = ordinary,
                reason = endReason,
            )
        }
    }

    private fun clearPendingRemotePlay() {
        mainHandler.removeCallbacks(remotePlayTimeout)
        pendingRemotePlayToken = null
        remotePlayDispatched = false
        remotePlayBefore = null
        remotePlaySavedDeadlineMs = 0L
        remotePlaySavedHoldEndedToken = null
    }

    fun attach(activity: Activity, methodChannel: MethodChannel) {
        owner = activity
        channel = methodChannel
        methodChannel.setMethodCallHandler(this)
    }

    fun detach(leaving: Activity) {
        if (owner !== leaving) return
        clear(leaving.applicationContext)
        channel?.setMethodCallHandler(null)
        channel = null
        owner = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val activity = owner ?: return result.success(null)
        when (call.method) {
            "start" -> {
                clear(activity.applicationContext)
                result.success(Build.VERSION.SDK_INT)
            }
            "show" -> {
                try {
                    show(activity, call)
                } catch (_: RuntimeException) {
                    // Without its controls, what plays goes on.
                }
                result.success(null)
            }
            "clear" -> {
                clear(activity.applicationContext)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /** A button of the session or the notification that shows [token]. */
    fun press(action: String, token: Int, positionMs: Long? = null) {
        channel?.invokeMethod(
            "command",
            buildMap {
                put("token", token)
                put("action", action)
                positionMs?.let { put("positionMs", it) }
            },
        )
    }

    fun dismiss(context: Context, dismissedToken: Int) {
        dismissed = dismissedToken
        val current = desired
        // Swiping a paused notification away ends any paused foreground hold.
        if (current != null && current.token == dismissedToken && !current.playing && !current.preparing) {
            holdEndedToken = dismissedToken
            if (pendingRemotePlayToken == dismissedToken) clearPendingRemotePlay()
            desired = current.copy(holdForeground = false)
            MediaPlaybackService.requestStop(
                context.applicationContext,
                detach = false,
                reason = "dismissed",
            )
        }
    }

    /**
     * Handles a notification or session `play` action, promoting the service
     * synchronously when eligible and waiting for cold `onStartCommand()`
     * confirmation before asking Dart to resume.
     */
    fun onRemotePlay(context: Context, pressedToken: Int) {
        if (!listening) {
            cancel(context)
            return
        }
        val current = desired ?: return
        if (current.token != pressedToken || current.playing || current.preparing) {
            return
        }
        if (!current.canPlay) return
        if (current.video) {
            // Video never uses the foreground service; forward Play directly (#750, #756).
            press("play", pressedToken)
            return
        }
        val appContext = context.applicationContext
        val open = lastOpen ?: openIntent(appContext)
        remotePlaySavedDeadlineMs = MediaPlaybackService.currentPauseDeadlineMs
        remotePlaySavedHoldEndedToken = holdEndedToken
        remotePlayBefore = current
        pendingRemotePlayToken = pressedToken
        remotePlayDispatched = false
        holdEndedToken = null
        val promoting = current.copy(playing = false, preparing = true, holdForeground = true)
        val notification = buildNotification(appContext, session, open, promoting, ongoing = true)
        if (notification == null) {
            clearPendingRemotePlay()
            return
        }
        val failure = MediaPlaybackService.requestForeground(
            appContext,
            pressedToken,
            notification,
            preparing = true,
            pausedHold = false,
        )
        if (failure != null) {
            clearPendingRemotePlay()
            onServiceFailed(pressedToken, failure)
            return
        }
        mainHandler.removeCallbacks(remotePlayTimeout)
        mainHandler.postDelayed(remotePlayTimeout, REMOTE_PLAY_ACK_MS)
        if (MediaPlaybackService.state == MediaPlaybackService.State.FOREGROUND ||
            MediaPlaybackService.state == MediaPlaybackService.State.PAUSED_HELD
        ) {
            dispatchPendingRemotePlay(pressedToken)
        }
    }

    private fun dispatchPendingRemotePlay(forToken: Int) {
        if (pendingRemotePlayToken != forToken || remotePlayDispatched) return
        remotePlayDispatched = true
        press("play", forToken)
    }

    fun onServiceForeground(forToken: Int) {
        emitServiceState(forToken, "foreground", null)
        dispatchPendingRemotePlay(forToken)
    }

    fun onServiceFailed(forToken: Int, reason: String) {
        if (pendingRemotePlayToken == forToken) clearPendingRemotePlay()
        emitServiceState(forToken, "failed", reason)
    }

    fun onServiceStopped(forToken: Int, reason: String? = null) {
        if (pendingRemotePlayToken == forToken) clearPendingRemotePlay()
        emitServiceState(forToken, "stopped", reason)
    }

    fun onPauseHoldExpired(context: Context) {
        val current = desired ?: run {
            MediaPlaybackService.requestStop(context.applicationContext, detach = false, reason = "expired")
            return
        }
        holdEndedToken = current.token
        if (pendingRemotePlayToken == current.token) clearPendingRemotePlay()
        desired = current.copy(holdForeground = false)
        val live = session
        val open = lastOpen ?: openIntent(context.applicationContext)
        val paused = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && dismissed != current.token) {
            buildNotification(context.applicationContext, live, open, current, ongoing = false)
        } else {
            null
        }
        MediaPlaybackService.requestStop(
            context.applicationContext,
            detach = paused != null,
            pausedNotification = paused,
            reason = "expired",
        )
    }

    fun onTaskRemoved(context: Context) {
        val active = token
        clearPendingRemotePlay()
        if (listening) {
            press("stop", active)
        }
        SpeechBridge.stopFromService()
        SpeechFocusBridge.releaseAll()
        clear(context.applicationContext, reason = "removed")
    }

    private fun emitServiceState(forToken: Int, state: String, reason: String?) {
        channel?.invokeMethod(
            "serviceState",
            buildMap {
                put("token", forToken)
                put("state", state)
                reason?.let { put("reason", it) }
            },
        )
    }

    /** Whether somebody hears [press]. */
    val listening: Boolean get() = channel != null

    fun cancel(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        manager.cancel(LEGACY_TAG, ID)
        manager.cancel(ID)
    }

    private fun clear(context: Context, reason: String? = null) {
        clearPendingRemotePlay()
        desired = null
        dismissed = null
        holdEndedToken = null
        MediaPlaybackService.requestStop(context, detach = false, reason = reason)
        cancel(context)
        session?.run {
            isActive = false
            release()
        }
        session = null
    }

    /** What is pressed while [token] shows; the next one has its own. */
    private class Presses(private val token: Int) : MediaSession.Callback() {
        override fun onPlay() {
            val ctx = owner?.applicationContext
            if (ctx != null) onRemotePlay(ctx, token) else press("play", token)
        }
        override fun onPause() = press("pause", token)
        override fun onStop() = press("stop", token)
        override fun onSeekTo(pos: Long) = press("seek", token, pos)
        override fun onCustomAction(action: String, extras: Bundle?) {
            if (action == "stop") press("stop", token)
        }
    }

    private fun openIntent(context: Context): PendingIntent = PendingIntent.getActivity(
        context,
        0,
        Intent(context, MainActivity::class.java)
            .setAction(Intent.ACTION_MAIN)
            .addCategory(Intent.CATEGORY_LAUNCHER)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_NEW_TASK),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    private fun show(activity: Activity, call: MethodCall) {
        val title = call.argument<String>("title") ?: return
        val stopLabel = call.argument<String>("stopLabel") ?: return
        val video = call.argument<Boolean>("video") == true
        val playing = call.argument<Boolean>("playing") == true
        val preparing = call.argument<Boolean>("preparing") == true
        val canPlay = call.argument<Boolean>("canPlay") == true
        val holdForeground = call.argument<Boolean>("holdForeground") == true
        val position = call.argument<Number>("positionMs")?.toLong() ?: 0L
        val duration = call.argument<Number>("durationMs")?.toLong() ?: 0L
        val next = call.argument<Number>("token")?.toInt() ?: return
        val holdBlocked = !playing && !preparing && (holdEndedToken == next || dismissed == next)
        val snapshot = MediaSnapshot(
            token = next,
            title = title,
            stopLabel = stopLabel,
            video = video,
            playing = playing,
            preparing = preparing,
            canPlay = canPlay,
            holdForeground = if (holdBlocked) false else holdForeground,
            positionMs = position,
            durationMs = duration,
        )
        val another = session == null || next != token
        if (another) {
            holdEndedToken = null
            if (pendingRemotePlayToken != null && pendingRemotePlayToken != next) {
                clearPendingRemotePlay()
            }
        }
        if (pendingRemotePlayToken == next && (playing || preparing || !canPlay)) {
            clearPendingRemotePlay()
        }
        token = next
        desired = snapshot

        val context = activity.applicationContext
        val open = openIntent(context).also { lastOpen = it }
        context.getSystemService(NotificationManager::class.java)?.cancel(LEGACY_TAG, ID)
        val live = session ?: MediaSession(context, "CodeWalk").also {
            it.setSessionActivity(open)
            // Android 7 gives a headset's button only to a session that says so.
            @Suppress("DEPRECATION")
            it.setFlags(
                MediaSession.FLAG_HANDLES_MEDIA_BUTTONS or
                    MediaSession.FLAG_HANDLES_TRANSPORT_CONTROLS,
            )
            session = it
        }
        if (another) live.setCallback(Presses(next))
        live.setMetadata(
            MediaMetadata.Builder()
                .putString(MediaMetadata.METADATA_KEY_TITLE, title)
                .putString(MediaMetadata.METADATA_KEY_ARTIST, "CodeWalk")
                .apply {
                    if (duration > 0) putLong(MediaMetadata.METADATA_KEY_DURATION, duration)
                }
                .build(),
        )
        var actions = PlaybackState.ACTION_PAUSE or PlaybackState.ACTION_STOP
        if (playing || preparing || canPlay) {
            actions = actions or PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PLAY_PAUSE
        }
        if (duration > 0 && !preparing) actions = actions or PlaybackState.ACTION_SEEK_TO
        val playbackState = when {
            preparing -> PlaybackState.STATE_BUFFERING
            playing -> PlaybackState.STATE_PLAYING
            else -> PlaybackState.STATE_PAUSED
        }
        live.setPlaybackState(
            PlaybackState.Builder()
                .setActions(actions)
                .setState(playbackState, position, if (playing) 1f else 0f)
                // Android 13 and later make the buttons of these.
                .addCustomAction(
                    PlaybackState.CustomAction.Builder(
                        "stop",
                        stopLabel,
                        R.drawable.ic_media_stop,
                    ).build(),
                )
                .build(),
        )
        live.isActive = true

        if (playing || preparing) {
            dismissed = null
            holdEndedToken = null
        }
        if (snapshot.wantsForeground) {
            val pausedHold = !playing && !preparing && holdForeground
            val notification = buildNotification(context, live, open, snapshot, ongoing = true)
                ?: return
            val failure = MediaPlaybackService.requestForeground(
                context,
                next,
                notification,
                preparing = preparing,
                pausedHold = pausedHold,
            )
            if (failure != null) {
                onServiceFailed(next, failure)
            } else if (MediaPlaybackService.state == MediaPlaybackService.State.FOREGROUND ||
                MediaPlaybackService.state == MediaPlaybackService.State.PAUSED_HELD
            ) {
                onServiceForeground(next)
            }
            return
        }

        // Video or non-held paused state: stop any running service and show
        // only an ordinary notification on API 26+ (unless dismissed).
        val ordinary = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && dismissed != next) {
            buildNotification(context, live, open, snapshot, ongoing = false)
        } else {
            null
        }
        MediaPlaybackService.requestStop(
            context,
            detach = ordinary != null,
            pausedNotification = ordinary,
        )
    }

    private fun buildNotification(
        context: Context,
        live: MediaSession?,
        open: PendingIntent,
        snapshot: MediaSnapshot,
        ongoing: Boolean,
    ): Notification? {
        // Before Android 8, detached notifications never expire, so only
        // active foreground notifications are shown there.
        if (!ongoing && Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return null
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            MediaPlaybackService.ensureChannel(context)
            Notification.Builder(context, MediaPlaybackService.CHANNEL_ID)
                .setTimeoutAfter(if (ongoing) 0L else PAUSED_EXPIRES_MS)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }
        if (ongoing && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        // Before Android 13 the buttons are the notification's own.
        val buttons = mutableListOf<Notification.Action>()
        if (snapshot.playing || snapshot.preparing) {
            buttons += button(context, "pause", android.R.drawable.ic_media_pause, 1)
        } else if (snapshot.canPlay) {
            buttons += button(context, "play", android.R.drawable.ic_media_play, 2)
        }
        buttons += button(context, "stop", R.drawable.ic_media_stop, 3, snapshot.stopLabel)
        buttons.forEach(builder::addAction)
        val style = Notification.MediaStyle()
            .setShowActionsInCompactView(*buttons.indices.toList().toIntArray())
        live?.let { style.setMediaSession(it.sessionToken) }
        return builder
            .setSmallIcon(R.drawable.ic_stat_codewalk)
            .setContentTitle(snapshot.title)
            .setContentText("CodeWalk")
            .setContentIntent(open)
            .setCategory(Notification.CATEGORY_TRANSPORT)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setOngoing(ongoing && (snapshot.playing || snapshot.preparing))
            .setDeleteIntent(broadcast(context, DISMISS, 0))
            .setStyle(style)
            .build()
    }

    private fun broadcast(context: Context, action: String, request: Int): PendingIntent =
        PendingIntent.getBroadcast(
            context,
            // One of its own for each audio or video, so a late press keeps
            // the token it was shown with.
            token * 4 + request,
            Intent(context, MediaActionReceiver::class.java)
                .putExtra(EXTRA_ACTION, action)
                .putExtra(EXTRA_TOKEN, token),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

    private fun button(
        context: Context,
        action: String,
        icon: Int,
        request: Int,
        label: String = action,
    ): Notification.Action = Notification.Action.Builder(
        Icon.createWithResource(context, icon),
        label,
        broadcast(context, action, request),
    ).build()
}

/** The buttons of the media notification, before Android 13. */
class MediaActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.getStringExtra(MediaControlsBridge.EXTRA_ACTION) ?: return
        if (!MediaControlsBridge.listening) {
            // The app that played is gone.
            MediaControlsBridge.cancel(context)
            MediaPlaybackService.requestStop(context.applicationContext, detach = false)
            return
        }
        val token = intent.getIntExtra(MediaControlsBridge.EXTRA_TOKEN, 0)
        when (action) {
            MediaControlsBridge.DISMISS -> MediaControlsBridge.dismiss(context, token)
            MediaPlaybackService.PAUSE_EXPIRED_ACTION -> MediaControlsBridge.onPauseHoldExpired(context)
            "play" -> MediaControlsBridge.onRemotePlay(context, token)
            else -> MediaControlsBridge.press(action, token)
        }
    }
}
