package com.verseles.codewalk

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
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
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * The system's controls for the audio or video that plays (#750): a media
 * session, for the lock screen, the shade and a headset's button, and the
 * notification that shows it. It plays nothing and asks for no sound: Dart
 * does what is pressed. There is no foreground service, so the system may
 * silence or end the app once it is out of sight.
 */
object MediaControlsBridge : MethodChannel.MethodCallHandler {
    const val CHANNEL_NAME = "com.verseles.codewalk/v2-media-controls"
    const val EXTRA_ACTION = "action"
    const val EXTRA_TOKEN = "token"
    const val DISMISS = "dismiss"

    private const val NOTIFICATIONS = "codewalk_media"
    private const val TAG = "cw-media"
    private const val ID = 0xC0DF

    // Dart tells what plays every few seconds, and what is paused every few
    // minutes. An app the system killed tells nothing, and its notification
    // goes by itself.
    private const val PLAYING_EXPIRES_MS = 60_000L
    private const val PAUSED_EXPIRES_MS = 600_000L

    private var owner: Activity? = null
    private var channel: MethodChannel? = null
    private var session: MediaSession? = null
    private var token = 0

    // The paused one whose notification was swiped away: it is told again
    // every few minutes, and stays away until it plays.
    private var dismissed: Int? = null

    fun attach(activity: Activity, methodChannel: MethodChannel) {
        owner = activity
        channel = methodChannel
        methodChannel.setMethodCallHandler(this)
    }

    fun detach(leaving: Activity) {
        if (owner !== leaving) return
        clear(leaving)
        channel?.setMethodCallHandler(null)
        channel = null
        owner = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val activity = owner ?: return result.success(null)
        when (call.method) {
            "start" -> {
                clear(activity)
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
                clear(activity)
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

    fun dismiss(token: Int) {
        dismissed = token
    }

    /** Whether somebody hears [press]. */
    val listening: Boolean get() = channel != null

    fun cancel(context: Context) {
        context.getSystemService(NotificationManager::class.java)?.cancel(TAG, ID)
    }

    private fun clear(context: Context) {
        cancel(context)
        session?.run {
            isActive = false
            release()
        }
        session = null
    }

    /** What is pressed while [token] shows; the next one has its own. */
    private class Presses(private val token: Int) : MediaSession.Callback() {
        override fun onPlay() = press("play", token)
        override fun onPause() = press("pause", token)
        override fun onStop() = press("stop", token)
        override fun onSeekTo(pos: Long) = press("seek", token, pos)
        override fun onCustomAction(action: String, extras: Bundle?) {
            if (action == "stop") press("stop", token)
        }
    }

    private fun show(activity: Activity, call: MethodCall) {
        val title = call.argument<String>("title") ?: return
        val stopLabel = call.argument<String>("stopLabel") ?: return
        val playing = call.argument<Boolean>("playing") == true
        val canPlay = call.argument<Boolean>("canPlay") == true
        val position = call.argument<Number>("positionMs")?.toLong() ?: 0L
        val duration = call.argument<Number>("durationMs")?.toLong() ?: 0L
        val next = call.argument<Number>("token")?.toInt() ?: return
        val another = session == null || next != token
        token = next

        val context = activity.applicationContext
        val open = PendingIntent.getActivity(
            context,
            0,
            Intent(context, MainActivity::class.java)
                .setAction(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_LAUNCHER)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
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
        if (playing || canPlay) {
            actions = actions or PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PLAY_PAUSE
        }
        if (duration > 0) actions = actions or PlaybackState.ACTION_SEEK_TO
        live.setPlaybackState(
            PlaybackState.Builder()
                .setActions(actions)
                .setState(
                    if (playing) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED,
                    position,
                    if (playing) 1f else 0f,
                )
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
        notify(context, live, open, title, stopLabel, playing, canPlay)
    }

    private fun notify(
        context: Context,
        live: MediaSession,
        open: PendingIntent,
        title: String,
        stopLabel: String,
        playing: Boolean,
        canPlay: Boolean,
    ) {
        // Before Android 8 none expires, so one of a killed app would stay:
        // the session alone serves a headset's button there.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        if (playing) dismissed = null else if (dismissed == token) return
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        manager.createNotificationChannel(
            NotificationChannel(
                NOTIFICATIONS,
                "CodeWalk",
                NotificationManager.IMPORTANCE_LOW,
            ).apply { setShowBadge(false) },
        )
        val builder = Notification.Builder(context, NOTIFICATIONS)
            .setTimeoutAfter(if (playing) PLAYING_EXPIRES_MS else PAUSED_EXPIRES_MS)
        // Before Android 13 the buttons are the notification's own.
        val buttons = mutableListOf<Notification.Action>()
        if (playing) {
            buttons += button(context, "pause", android.R.drawable.ic_media_pause, 1)
        } else if (canPlay) {
            buttons += button(context, "play", android.R.drawable.ic_media_play, 2)
        }
        buttons += button(context, "stop", R.drawable.ic_media_stop, 3, stopLabel)
        buttons.forEach(builder::addAction)
        manager.notify(
            TAG,
            ID,
            builder
                .setSmallIcon(R.drawable.ic_stat_codewalk)
                .setContentTitle(title)
                .setContentText("CodeWalk")
                .setContentIntent(open)
                .setCategory(Notification.CATEGORY_TRANSPORT)
                .setVisibility(Notification.VISIBILITY_PRIVATE)
                .setOnlyAlertOnce(true)
                .setShowWhen(false)
                .setOngoing(playing)
                .setDeleteIntent(broadcast(context, DISMISS, 0))
                .setStyle(
                    Notification.MediaStyle()
                        .setMediaSession(live.sessionToken)
                        .setShowActionsInCompactView(*buttons.indices.toList().toIntArray()),
                )
                .build(),
        )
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
            return
        }
        val token = intent.getIntExtra(MediaControlsBridge.EXTRA_TOKEN, 0)
        if (action == MediaControlsBridge.DISMISS) {
            MediaControlsBridge.dismiss(token)
        } else {
            MediaControlsBridge.press(action, token)
        }
    }
}
