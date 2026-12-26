package com.verseles.codewalk

import android.app.Activity
import io.flutter.plugin.common.BinaryMessenger
import java.io.File
import kotlin.concurrent.thread

/**
 * Google Play updates this build, so it has no updater of its own (#737). The
 * build published on GitHub compiles `src/github` instead.
 */
@Suppress("UNUSED_PARAMETER")
object AppUpdates {
    fun attach(activity: Activity, messenger: BinaryMessenger) {
        // An update the GitHub build downloaded and never installed.
        val leftover = File(activity.applicationContext.noBackupFilesDir, "updates")
        thread(name = "leftover-updates") { leftover.deleteRecursively() }
    }

    fun onResume(activity: Activity) = Unit

    fun onActivityResult(requestCode: Int): Boolean = false

    fun onRequestPermissionsResult(requestCode: Int): Boolean = false

    fun detach(activity: Activity) = Unit
}
