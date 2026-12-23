package com.verseles.codewalk

import android.annotation.SuppressLint
import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.android.gms.location.ActivityRecognition
import com.google.android.gms.location.ActivityRecognitionResult
import com.google.android.gms.location.DetectedActivity
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * What Android knows about its user being in a car (#667, ADR-077): Android
 * Auto, the Bluetooth audio device chosen as the user's car and, where
 * allowed, physical activity. Dart watches only while the app shows, and
 * nothing here is kept.
 */
object DrivingBridge : MethodChannel.MethodCallHandler {
    const val CHANNEL_NAME = "com.verseles.codewalk/v2-driving"

    private const val REQ_ACTIVITY = 0x435A
    private const val INTERVAL_MS = 20_000L

    // AndroidX's CarConnection contract, read without its library.
    private const val CAR_ACTION = "androidx.car.app.connection.action.CAR_CONNECTION_UPDATED"
    private const val CAR_COLUMN = "CarConnectionState"
    private val carUri = Uri.parse("content://androidx.car.app.connection")

    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()

    private var owner: Activity? = null
    private var channel: MethodChannel? = null
    private var asking: MethodChannel.Result? = null

    private var watching = false
    private var activityOn = false
    private var car: String? = null
    private var projected = false
    private var told: Boolean? = null

    private val permission: String
        get() = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            "android.permission.ACTIVITY_RECOGNITION"
        } else {
            "com.google.android.gms.permission.ACTIVITY_RECOGNITION"
        }

    fun attach(activity: Activity, methodChannel: MethodChannel) {
        owner = activity
        channel = methodChannel
        methodChannel.setMethodCallHandler(this)
    }

    fun detach(leaving: Activity) {
        if (owner !== leaving) return
        unwatch(leaving.applicationContext)
        asking?.success("ask")
        asking = null
        owner = null
        channel?.setMethodCallHandler(null)
        channel = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val activity = owner
        if (activity == null) {
            result.success(null)
            return
        }
        val context = activity.applicationContext
        when (call.method) {
            "activityAccess" -> result.success(activityAccess(context))
            "requestActivity" -> requestActivity(activity, result)
            "carAudio" -> result.success(carAudio(context))
            "watch" -> {
                watch(context, call.argument<Boolean>("activity") == true, call.argument("car"))
                result.success(null)
            }
            "unwatch" -> {
                unwatch(context)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun activityAccess(context: Context): String {
        val services = try {
            GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(context)
        } catch (_: Exception) {
            ConnectionResult.SERVICE_INVALID
        }
        return when {
            services != ConnectionResult.SUCCESS -> "unavailable"
            context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED -> "granted"
            else -> "ask"
        }
    }

    private fun requestActivity(activity: Activity, result: MethodChannel.Result) {
        val access = activityAccess(activity.applicationContext)
        if (access != "ask" || asking != null) {
            result.success(access)
            return
        }
        asking = result
        activity.requestPermissions(arrayOf(permission), REQ_ACTIVITY)
    }

    fun onRequestPermissionsResult(
        activity: Activity,
        requestCode: Int,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != REQ_ACTIVITY) return false
        val result = asking ?: return true
        asking = null
        result.success(
            when {
                // Interrupted: the user answered nothing.
                grantResults.isEmpty() -> "ask"
                grantResults[0] == PackageManager.PERMISSION_GRANTED ->
                    activityAccess(activity.applicationContext)
                activity.shouldShowRequestPermissionRationale(permission) -> "ask"
                else -> "blocked"
            },
        )
        return true
    }

    @SuppressLint("UnspecifiedRegisterReceiverFlag")
    private fun watch(context: Context, activity: Boolean, name: String?) {
        car = name
        told = null
        if (!watching) {
            watching = true
            val filter = IntentFilter(CAR_ACTION)
            // Android Auto is another app; the intent itself is never read.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.registerReceiver(carReceiver, filter, Context.RECEIVER_EXPORTED)
            } else {
                context.registerReceiver(carReceiver, filter)
            }
            audio(context)?.registerAudioDeviceCallback(audioCallback, main)
        }
        queryCar(context)
        setActivityUpdates(context, activity)
    }

    private fun unwatch(context: Context) {
        if (!watching) return
        watching = false
        projected = false
        context.unregisterReceiver(carReceiver)
        audio(context)?.unregisterAudioDeviceCallback(audioCallback)
        setActivityUpdates(context, false)
    }

    private val carReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = queryCar(context.applicationContext)
    }

    private val audioCallback = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>) = tellCar()
        override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>) = tellCar()
    }

    private fun queryCar(context: Context) {
        worker.execute {
            val state = try {
                context.contentResolver.query(carUri, arrayOf(CAR_COLUMN), null, null, null)?.use {
                    val column = it.getColumnIndex(CAR_COLUMN)
                    if (column >= 0 && it.moveToNext()) it.getInt(column) else 0
                } ?: 0
            } catch (_: Exception) {
                0
            }
            main.post {
                projected = state != 0
                tellCar()
            }
        }
    }

    private fun tellCar() {
        val context = owner?.applicationContext ?: return
        if (!watching) return
        val connected = projected || car?.let { it in carAudio(context) } == true
        if (connected == told) return
        told = connected
        channel?.invokeMethod("car", connected)
    }

    private fun audio(context: Context) =
        context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager

    // The name comes without BLUETOOTH_CONNECT; Android puts the phone's own
    // model where a device has none.
    private fun carAudio(context: Context): List<String> =
        audio(context)?.getDevices(AudioManager.GET_DEVICES_OUTPUTS).orEmpty()
            .filter {
                it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
                    it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                    (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                        (it.type == AudioDeviceInfo.TYPE_BLE_HEADSET ||
                            it.type == AudioDeviceInfo.TYPE_BLE_SPEAKER))
            }
            .map { it.productName?.toString()?.trim().orEmpty() }
            .filter { it.isNotEmpty() && it != Build.MODEL }
            .distinct()

    @SuppressLint("MissingPermission")
    private fun setActivityUpdates(context: Context, on: Boolean) {
        if (on == activityOn) return
        activityOn = on
        try {
            val client = ActivityRecognition.getClient(context)
            if (on) {
                // Refused, a later watch asks again.
                client.requestActivityUpdates(INTERVAL_MS, activityIntent(context))
                    .addOnFailureListener { activityOn = false }
            } else {
                client.removeActivityUpdates(activityIntent(context))
            }
        } catch (_: Exception) {
            // Refused or gone meanwhile: the car's own signals remain.
            activityOn = false
        }
    }

    private fun activityIntent(context: Context): PendingIntent = PendingIntent.getBroadcast(
        context,
        0,
        // Its own package and class, since Play services fills the intent in.
        Intent(context, DrivingActivityReceiver::class.java),
        PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0,
    )

    @SuppressLint("MissingPermission")
    fun onActivity(context: Context, intent: Intent) {
        if (!activityOn) {
            // Left behind by a process that ended without a goodbye.
            try {
                ActivityRecognition.getClient(context.applicationContext)
                    .removeActivityUpdates(activityIntent(context.applicationContext))
            } catch (_: Exception) {
            }
            return
        }
        val seen = ActivityRecognitionResult.extractResult(intent)?.mostProbableActivity ?: return
        channel?.invokeMethod(
            "activity",
            mapOf(
                "inVehicle" to (seen.type == DetectedActivity.IN_VEHICLE),
                "confidence" to seen.confidence,
            ),
        )
    }
}

/** Gets the physical activity [DrivingBridge] asked Play services for. */
class DrivingActivityReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = DrivingBridge.onActivity(context, intent)
}
