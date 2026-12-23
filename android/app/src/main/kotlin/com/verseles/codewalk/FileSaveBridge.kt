package com.verseles.codewalk

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.util.concurrent.Executors

/**
 * Saves a file of this app's cache where the user chooses (#692), without
 * holding it in memory: the system's own "create document" screen, then a
 * copy in pieces off the main thread. One request at a time; answers
 * `"saved"`, `"cancelled"` or `"failed"`.
 */
object FileSaveBridge : MethodChannel.MethodCallHandler {
    const val CHANNEL_NAME = "com.verseles.codewalk/v2-file-save"
    const val REQ_CREATE_DOCUMENT = 0x4359

    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor()

    private var activity: Activity? = null
    private var channel: MethodChannel? = null

    private class Request(val source: File, val result: MethodChannel.Result) {
        var copying = false
    }

    private var pending: Request? = null

    fun attach(activity: Activity, channel: MethodChannel) {
        this.activity = activity
        this.channel = channel
        channel.setMethodCallHandler(this)
    }

    /**
     * A screen that goes away under the picker answers now, not never; a copy
     * already running needs no screen and answers when it ends.
     */
    fun detach(leavingActivity: Activity) {
        if (activity !== leavingActivity) return
        activity = null
        channel?.setMethodCallHandler(null)
        channel = null
        pending?.takeIf { !it.copying }?.let { finish(it, "failed") }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "save") {
            result.notImplemented()
            return
        }
        val host = activity
        val source = host?.let { cachedFile(it, call.argument<String>("path")) }
        val name = call.argument<String>("name")
        if (host == null || source == null || name.isNullOrEmpty() || pending != null) {
            result.success("failed")
            return
        }
        val request = Request(source, result)
        pending = request
        val type = MimeTypeMap.getSingleton()
            .getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase())
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(type ?: "application/octet-stream")
            .putExtra(Intent.EXTRA_TITLE, name)
        try {
            host.startActivityForResult(intent, REQ_CREATE_DOCUMENT)
        } catch (_: Exception) {
            finish(request, "failed")
        }
    }

    fun onActivityResult(
        context: Context,
        requestCode: Int,
        resultCode: Int,
        data: Intent?,
    ): Boolean {
        if (requestCode != REQ_CREATE_DOCUMENT) return false
        val target = if (resultCode == Activity.RESULT_OK) data?.data else null
        val app = context.applicationContext
        val request = pending
        if (request == null || request.copying) {
            // Its request ended with an earlier screen.
            target?.let { uri -> executor.execute { deleteIfEmpty(app, uri) } }
            return true
        }
        if (target == null) {
            finish(request, "cancelled")
            return true
        }
        request.copying = true
        executor.execute {
            // The screen also lets the person pick a document that exists: only
            // one that was empty before the copy may go when the copy fails.
            val empty = isEmpty(app, target)
            val saved = copy(app, request.source, target)
            if (!saved && empty) delete(app, target)
            mainHandler.post { finish(request, if (saved) "saved" else "failed") }
        }
        return true
    }

    private fun finish(request: Request, outcome: String) {
        if (pending !== request) return
        pending = null
        try {
            request.result.success(outcome)
        } catch (_: Exception) {
            // The engine that asked is gone.
        }
    }

    /** Only a regular file under this app's cache, both paths resolved. */
    private fun cachedFile(context: Context, path: String?): File? = try {
        val root = context.cacheDir.canonicalFile
        path?.let { File(it).canonicalFile }
            ?.takeIf { it.isFile && it.path.startsWith(root.path + File.separator) }
    } catch (_: Exception) {
        null
    }

    private fun copy(context: Context, source: File, target: Uri): Boolean = try {
        // The source first: opening the target empties it.
        FileInputStream(source).use { input ->
            context.contentResolver.openOutputStream(target, "wt")?.use { output ->
                input.copyTo(output, 64 * 1024)
                true
            } ?: false
        }
    } catch (_: Exception) {
        false
    }

    /** Whether [target] is known to hold nothing; an unknown size is not. */
    private fun isEmpty(context: Context, target: Uri): Boolean = try {
        context.contentResolver
            .query(target, arrayOf(OpenableColumns.SIZE), null, null, null)
            ?.use { it.moveToFirst() && !it.isNull(0) && it.getLong(0) == 0L }
            ?: false
    } catch (_: Exception) {
        false
    }

    private fun deleteIfEmpty(context: Context, target: Uri) {
        if (isEmpty(context, target)) delete(context, target)
    }

    private fun delete(context: Context, target: Uri) {
        try {
            DocumentsContract.deleteDocument(context.contentResolver, target)
        } catch (_: Exception) {
            // The provider keeps it.
        }
    }
}
