package com.verseles.codewalk

import android.app.Activity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * The activity's hooks into the self-updater of the build published on GitHub.
 * The Google Play build compiles `src/play` instead, which has no updater (#737).
 */
object AppUpdates {
    fun attach(activity: Activity, messenger: BinaryMessenger) =
        ApkInstallBridge.attach(
            activity,
            MethodChannel(messenger, ApkInstallBridge.CHANNEL_NAME),
        )

    fun onResume(activity: Activity) = ApkInstallBridge.onActivityResume(activity)

    fun onActivityResult(requestCode: Int): Boolean =
        ApkInstallBridge.onActivityResult(requestCode)

    fun onRequestPermissionsResult(requestCode: Int): Boolean =
        ApkInstallBridge.onRequestPermissionsResult(requestCode)

    fun detach(activity: Activity) = ApkInstallBridge.detach(activity)
}
