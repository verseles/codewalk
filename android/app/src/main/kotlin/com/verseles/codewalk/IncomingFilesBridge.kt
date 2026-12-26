package com.verseles.codewalk

import android.app.Activity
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
 *
 * A [Batch] owns all a drop holds: the permission and each file's stream. It
 * lives on the main thread, which counts the work it has under way; what it
 * holds is let go of in [settle] alone, once it is released and that work,
 * which still uses it, has ended.
 */
object IncomingFilesBridge : MethodChannel.MethodCallHandler, View.OnDragListener {
    const val CHANNEL_NAME = "com.verseles.codewalk/v2-incoming-files"
    private const val PIECE = 256 * 1024

    /**
     * How long the apps behind the files may take to say what they are; less
     * than Dart waits, so that one that never answers keeps out no other.
     */
    private const val DESCRIBED_WITHIN_MS = 90_000L

    private val mainHandler = Handler(Looper.getMainLooper())

    // One provider that never answers must not hold up the others.
    private val executor = Executors.newCachedThreadPool()

    private var activity: Activity? = null
    private var channel: MethodChannel? = null
    private var target: View? = null

    /** Dart's last word on whether a drop here would go in. */
    private var accepted = false

    /** The drag's types are all of text, which files may have too. */
    private var mayBeText = false

    /** A dropped file; its lock is held to open, read or close the stream. */
    private class Item(val uri: Uri) {
        var stream: InputStream? = null
    }

    /** What one URI turned out to be: a file, or why it is none. */
    private class Answer(val file: Map<String, Any?>?, val refusal: String?)

    private class Batch(val permission: DragAndDropPermissions?) {
        /** Read off the main thread too, before each step of work. */
        @Volatile var released = false
        var items = emptyList<Item>()
        var working = 0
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
            DragEvent.ACTION_DRAG_STARTED -> {
                val types = event.clipDescription
                mayBeText = types != null &&
                    (0 until types.mimeTypeCount).all { types.getMimeType(it).startsWith("text/") }
                return true
            }
            DragEvent.ACTION_DRAG_LOCATION ->
                channel?.invokeMethod("over", position(view, event) + ("text" to mayBeText))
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
        val uris = (0 until clip.itemCount).map { clip.getItemAt(it).uri }
        // Dragged words: nothing of this app's to say.
        if (uris.all { it == null }) return false
        // Asked for before anything is read, and kept until the release.
        val batch = Batch(host.requestDragAndDropPermissions(event))
        val id = ++lastId
        batches[id] = batch
        channel?.invokeMethod("dropped", position(view, event) + ("id" to id))
        hand(host.applicationContext, id, batch, uris)
        return true
    }

    /**
     * Runs [work] for [batch] off the main thread, and [then] back on it with
     * what it gave, or null when it failed.
     */
    private fun <T> work(batch: Batch, work: () -> T, then: (T?) -> Unit) {
        batch.working++
        executor.execute {
            val outcome = try {
                work()
            } catch (_: Exception) {
                null
            }
            mainHandler.post {
                batch.working--
                then(outcome)
                settle(batch)
            }
        }
    }

    /**
     * Tells Dart what [uris] hold, each asked on its own: one whose app fails
     * or never answers is refused, and the others go in. The one reader of a
     * clip's files.
     */
    private fun hand(context: Context, id: Int, batch: Batch, uris: List<Uri?>) {
        val answers = arrayOfNulls<Answer>(uris.size)
        var missing = uris.size
        var told = false
        val tell = Runnable {
            if (told || batch.released) return@Runnable
            told = true
            val ready = answers.indices.filter { answers[it]?.file != null }
            batch.items = ready.map { Item(uris[it]!!) }
            channel?.invokeMethod(
                "files",
                mapOf(
                    "id" to id,
                    "files" to ready.map { answers[it]!!.file },
                    "refused" to answers.filter { it?.file == null }
                        .map { it?.refusal ?: "unreadable" }.distinct(),
                ),
            )
        }
        mainHandler.postDelayed(tell, DESCRIBED_WITHIN_MS)
        uris.forEachIndexed { index, uri ->
            work(batch, { look(context, batch, uri) }) { answer ->
                answers[index] = answer
                if (--missing == 0) {
                    mainHandler.removeCallbacks(tell)
                    tell.run()
                }
            }
        }
    }

    private fun look(context: Context, batch: Batch, uri: Uri?): Answer? {
        if (uri == null || !isForeignContent(context, uri)) return Answer(null, "notAFile")
        if (batch.released) return null
        val type = context.contentResolver.getType(uri)
        if (type == DocumentsContract.Document.MIME_TYPE_DIR) return Answer(null, "folder")
        if (batch.released) return null
        return Answer(describe(context, uri) + ("mime" to type), null)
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
        work(batch, { piece(context, batch, item) }) { piece ->
            try {
                if (piece == null) result.error("unreadable", null, null) else result.success(piece)
            } catch (_: Exception) {
                // The engine that asked is gone.
            }
        }
    }

    private fun piece(context: Context, batch: Batch, item: Item): ByteArray? =
        synchronized(item) {
            if (batch.released) return null
            val stream = item.stream
                ?: context.contentResolver.openInputStream(item.uri)?.also { item.stream = it }
            if (stream == null || batch.released) null else piece(stream)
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

    /** Dart is done with the drop, or the activity goes away. */
    private fun release(id: Int) {
        val batch = batches.remove(id) ?: return
        batch.released = true
        settle(batch)
    }

    /**
     * The one place that lets go of what [batch] holds. A released batch gets
     * no more work, so this happens once.
     */
    private fun settle(batch: Batch) {
        if (!batch.released || batch.working > 0) return
        val items = batch.items
        executor.execute {
            items.forEach(::close)
            batch.permission?.release()
        }
    }

    private fun close(item: Item) = synchronized(item) {
        try {
            item.stream?.close()
        } catch (_: Exception) {
            // Nothing more can be done with it.
        }
        item.stream = null
    }
}
