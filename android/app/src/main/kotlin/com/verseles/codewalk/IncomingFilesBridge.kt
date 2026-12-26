package com.verseles.codewalk

import android.app.Activity
import android.content.ClipDescription
import android.content.ContentResolver
import android.content.Context
import android.net.Uri
import android.os.CancellationSignal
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
 * lives on the main thread, which knows the work it has under way. What it
 * holds is let go of in [settle] alone: a stream once nothing reads it and its
 * file has ended or the drop is released, the permission once no work is left.
 */
object IncomingFilesBridge : MethodChannel.MethodCallHandler, View.OnDragListener {
    const val CHANNEL_NAME = "com.verseles.codewalk/v2-incoming-files"
    private const val PIECE = 256 * 1024

    /**
     * How long the apps behind the files may take to say what they are; less
     * than Dart waits, so that one that never answers keeps out no other.
     */
    private const val DESCRIBED_WITHIN_MS = 90_000L

    /** How many of a drop's files are asked about at once. */
    private const val LOOKS_AT_ONCE = 8

    /**
     * How many calls to other apps may run at once, of all drops together. Some
     * cannot be cancelled, so apps that never answer may use them all up; what
     * waits then is refused at its deadline.
     */
    private const val CALLS_AT_ONCE = 16

    private val mainHandler = Handler(Looper.getMainLooper())

    // One provider that never answers must not hold up the others. No more than
    // CALLS_AT_ONCE of its threads call one; closing needs none of those.
    private val executor = Executors.newCachedThreadPool()

    private var activity: Activity? = null
    private var channel: MethodChannel? = null
    private var target: View? = null

    /** Dart's last word on whether a drop here would go in. */
    private var accepted = false

    /** The drag's types are all of text, which files may have too. */
    private var mayBeText = false

    /** A dropped file; only the one read under way touches its stream. */
    private class Item(val uri: Uri) {
        var stream: InputStream? = null
        var reading = false
        var ended = false
    }

    /** What one URI turned out to be: a file, or why it is none. */
    private class Answer(val file: Map<String, Any?>?, val refusal: String?)

    private class Batch(val permission: DragAndDropPermissions?) {
        /** Read off the main thread too, before each step of work. */
        @Volatile var released = false
        var items = emptyList<Item>()
        var working = 0

        /** One for each look under way: a signal can end only one query. */
        val looks = mutableSetOf<CancellationSignal>()

        /** Dart was told, or never will be. */
        var looked = false
        var deadline: Runnable? = null
    }

    /** The calls under way, and those waiting for one to end; main thread only. */
    private var calls = 0
    private val waiting = ArrayDeque<Pair<Batch, () -> Unit>>()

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
                mayBeText = types != null && types.mimeTypeCount > 0 &&
                    (0 until types.mimeTypeCount).map(types::getMimeType).all {
                        it.startsWith("text/") && it != ClipDescription.MIMETYPE_TEXT_URILIST
                    }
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
     * Runs [work] for [batch] off the main thread, in its turn, and [then] back
     * on it with what it gave, or null when it failed or came too late.
     */
    private fun <T> work(batch: Batch, work: () -> T, then: (T?) -> Unit) {
        if (batch.released) return then(null)
        if (calls == CALLS_AT_ONCE) {
            waiting.addLast(batch to { work(batch, work, then) })
            return
        }
        calls++
        batch.working++
        executor.execute {
            val outcome = try {
                work()
            } catch (_: Exception) {
                null
            }
            mainHandler.post {
                calls--
                batch.working--
                then(outcome)
                settle(batch)
                while (calls < CALLS_AT_ONCE) {
                    val (_, start) = waiting.removeFirstOrNull() ?: break
                    start()
                }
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
        var next = 0
        val tell = Runnable {
            endLooks(batch)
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
        fun lookAtNext() {
            if (next == uris.size || batch.looked) return
            val index = next++
            val signal = CancellationSignal()
            batch.looks += signal
            work(batch, { look(context, signal, uris[index]) }) { answer ->
                batch.looks -= signal
                if (!batch.looked) {
                    answers[index] = answer
                    if (--missing == 0) tell.run() else lookAtNext()
                }
            }
        }
        batch.deadline = tell
        mainHandler.postDelayed(tell, DESCRIBED_WITHIN_MS)
        repeat(LOOKS_AT_ONCE) { lookAtNext() }
    }

    /** Dart is told now, or never: what is not known yet is asked no more. */
    private fun endLooks(batch: Batch) {
        batch.deadline?.let { mainHandler.removeCallbacks(it) }
        batch.looked = true
        batch.looks.forEach { it.cancel() }
    }

    private fun look(context: Context, signal: CancellationSignal, uri: Uri?): Answer? {
        if (signal.isCanceled) return null
        if (uri == null || !isForeignContent(context, uri)) return Answer(null, "notAFile")
        val type = context.contentResolver.getType(uri)
        if (type == DocumentsContract.Document.MIME_TYPE_DIR) return Answer(null, "folder")
        if (signal.isCanceled) return null
        return Answer(describe(context, signal, uri) + ("mime" to type), null)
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

    private fun describe(context: Context, signal: CancellationSignal, uri: Uri): Map<String, Any?> {
        var name: String? = null
        var size: Long? = null
        context.contentResolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
            null,
            null,
            null,
            signal,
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
        if (context == null || batch == null || item == null || item.reading || item.ended) {
            result.error("gone", null, null)
            return
        }
        item.reading = true
        work(batch, { piece(context, batch, item) }) { piece ->
            item.reading = false
            // Its end, or a failure: nothing more is read from it.
            item.ended = piece == null || piece.isEmpty()
            try {
                if (piece == null) result.error("unreadable", null, null) else result.success(piece)
            } catch (_: Exception) {
                // The engine that asked is gone.
            }
        }
    }

    private fun piece(context: Context, batch: Batch, item: Item): ByteArray? {
        if (batch.released) return null
        val stream = item.stream
            ?: context.contentResolver.openInputStream(item.uri)?.also { item.stream = it }
        return if (stream == null || batch.released) null else piece(stream)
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
        endLooks(batch)
        // Its calls that still wait are not made: each ends here, with nothing.
        val mine = waiting.filter { it.first === batch }
        waiting.removeAll(mine)
        mine.forEach { (_, end) -> end() }
        settle(batch)
    }

    /**
     * The one place that lets go of what [batch] holds, called at the release
     * and after each piece of work. A released batch gets no more work, so its
     * permission goes once.
     */
    private fun settle(batch: Batch) {
        for (item in batch.items) {
            val stream = item.stream
            if (item.reading || stream == null || !(item.ended || batch.released)) continue
            item.stream = null
            executor.execute { close(stream) }
        }
        if (batch.released && batch.working == 0) batch.permission?.release()
    }

    private fun close(stream: InputStream) {
        try {
            stream.close()
        } catch (_: Exception) {
            // Nothing more can be done with it.
        }
    }
}
