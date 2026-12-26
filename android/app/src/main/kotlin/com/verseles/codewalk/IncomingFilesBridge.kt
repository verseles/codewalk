package com.verseles.codewalk

import android.app.Activity
import android.content.ClipData
import android.content.ContentResolver
import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.view.DragAndDropPermissions
import android.view.DragEvent
import android.view.View
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.InputStream
import java.util.concurrent.Executors

/**
 * Files dragged into the window from other apps (#738). Their bytes go to Dart
 * in pieces, read off the main thread while the other app's permission holds,
 * which is until Dart releases them. Dart never sees a URI.
 */
object IncomingFilesBridge : MethodChannel.MethodCallHandler, View.OnDragListener {
    const val CHANNEL_NAME = "com.verseles.codewalk/v2-incoming-files"
    private const val PIECE = 256 * 1024

    private val mainHandler = Handler(Looper.getMainLooper())

    // One provider that never answers must not hold up the others.
    private val executor = Executors.newCachedThreadPool()

    private var activity: Activity? = null
    private var channel: MethodChannel? = null
    private var target: View? = null

    /** Dart's last word on whether a drop here would go in. */
    private var accepted = false

    private class Item(val uri: Uri) {
        var stream: InputStream? = null
    }

    private class Batch(val permission: DragAndDropPermissions?) {
        @Volatile var released = false
        @Volatile var items = emptyList<Item>()
    }

    private val batches = HashMap<Int, Batch>()
    private var lastId = 0

    fun attach(activity: Activity, channel: MethodChannel) {
        this.activity = activity
        this.channel = channel
        channel.setMethodCallHandler(this)
    }

    /** [view] is the Flutter view, there once the activity is created. */
    fun listen(view: View?) {
        target = view
        view?.setOnDragListener(this)
    }

    fun detach(leavingActivity: Activity) {
        if (activity !== leavingActivity) return
        activity = null
        accepted = false
        target?.setOnDragListener(null)
        target = null
        channel?.setMethodCallHandler(null)
        channel = null
        batches.keys.toList().forEach(::release)
    }

    override fun onDrag(view: View, event: DragEvent): Boolean {
        when (event.action) {
            // Only who says yes here hears of the rest of the drag.
            DragEvent.ACTION_DRAG_STARTED -> return true
            DragEvent.ACTION_DRAG_LOCATION -> channel?.invokeMethod("over", position(view, event))
            DragEvent.ACTION_DRAG_EXITED, DragEvent.ACTION_DRAG_ENDED ->
                channel?.invokeMethod("left", null)
            DragEvent.ACTION_DROP -> return drop(view, event)
        }
        return true
    }

    private fun position(view: View, event: DragEvent): Map<String, Any> {
        val density = view.resources.displayMetrics.density
        return mapOf(
            "x" to (event.x / density).toDouble(),
            "y" to (event.y / density).toDouble(),
        )
    }

    private fun drop(view: View, event: DragEvent): Boolean {
        val host = activity ?: return false
        val clip = event.clipData
        if (!accepted || clip == null) return false
        // Asked for before anything is read, and kept until the release.
        val batch = Batch(host.requestDragAndDropPermissions(event))
        val id = ++lastId
        batches[id] = batch
        channel?.invokeMethod("dropped", position(view, event) + ("id" to id))
        hand(host.applicationContext, id, batch, clip)
        return true
    }

    /** Tells Dart what [clip] holds. The one reader of a clip's files. */
    private fun hand(context: Context, id: Int, batch: Batch, clip: ClipData) {
        val uris = (0 until clip.itemCount).map { clip.getItemAt(it).uri }
        executor.execute {
            val items = mutableListOf<Item>()
            val files = mutableListOf<Map<String, Any?>>()
            val refused = mutableSetOf<String>()
            for (uri in uris) {
                if (uri == null || !isForeignContent(context, uri)) {
                    refused += "notAFile"
                    continue
                }
                try {
                    val type = context.contentResolver.getType(uri)
                    if (type == DocumentsContract.Document.MIME_TYPE_DIR) {
                        refused += "folder"
                        continue
                    }
                    files += describe(context, uri) + ("mime" to type)
                    items += Item(uri)
                } catch (_: Exception) {
                    refused += "unreadable"
                }
            }
            batch.items = items
            mainHandler.post {
                channel?.invokeMethod(
                    "files",
                    mapOf("id" to id, "files" to files, "refused" to refused.toList()),
                )
            }
        }
    }

    /**
     * Only what another app offers through its provider. A `file:` path or
     * this app's own provider would make it read its private files for
     * whoever named them; a user ID before the authority hides neither.
     */
    private fun isForeignContent(context: Context, uri: Uri): Boolean {
        if (uri.scheme != ContentResolver.SCHEME_CONTENT) return false
        val authority = uri.authority?.substringAfterLast('@')
        if (authority.isNullOrEmpty()) return false
        val own = context.packageName
        if (authority == own || authority.startsWith("$own.")) return false
        return context.packageManager.resolveContentProvider(authority, 0)?.packageName != own
    }

    private fun describe(context: Context, uri: Uri): Map<String, Any?> {
        var name: String? = null
        var size: Long? = null
        context.contentResolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
            null,
            null,
            null,
        )?.use { row ->
            if (row.moveToFirst()) {
                val names = row.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val sizes = row.getColumnIndex(OpenableColumns.SIZE)
                if (names >= 0 && !row.isNull(names)) name = row.getString(names)
                // Some providers say 0 or less for a size they do not know.
                if (sizes >= 0 && !row.isNull(sizes)) size = row.getLong(sizes).takeIf { it > 0 }
            }
        }
        return mapOf("name" to name, "size" to size)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "accept" -> {
                accepted = call.arguments == true
                result.success(null)
            }
            "read" -> read(call.argument<Int>("id"), call.argument<Int>("index"), result)
            "release" -> {
                (call.arguments as? Int)?.let(::release)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun read(id: Int?, index: Int?, result: MethodChannel.Result) {
        val context = activity?.applicationContext
        val batch = batches[id]
        val item = index?.let { batch?.items?.getOrNull(it) }
        if (context == null || batch == null || item == null) {
            result.error("gone", null, null)
            return
        }
        executor.execute {
            val piece = try {
                val stream = item.stream
                    ?: context.contentResolver.openInputStream(item.uri)!!.also { item.stream = it }
                piece(stream)
            } catch (_: Exception) {
                null
            }
            // Released meanwhile, or at its end.
            if (piece == null || piece.isEmpty() || batch.released) close(item)
            mainHandler.post {
                try {
                    if (piece == null) result.error("unreadable", null, null) else result.success(piece)
                } catch (_: Exception) {
                    // The engine that asked is gone.
                }
            }
        }
    }

    /** The next bytes of [stream], none at its end. */
    private fun piece(stream: InputStream): ByteArray {
        val buffer = ByteArray(PIECE)
        var filled = 0
        while (filled < PIECE) {
            val read = stream.read(buffer, filled, PIECE - filled)
            if (read < 0) break
            filled += read
        }
        return buffer.copyOf(filled)
    }

    private fun release(id: Int) {
        val batch = batches.remove(id) ?: return
        batch.released = true
        executor.execute {
            batch.items.forEach(::close)
            batch.permission?.release()
        }
    }

    private fun close(item: Item) {
        try {
            item.stream?.close()
        } catch (_: Exception) {
            // Nothing more can be done with it.
        }
        item.stream = null
    }
}
