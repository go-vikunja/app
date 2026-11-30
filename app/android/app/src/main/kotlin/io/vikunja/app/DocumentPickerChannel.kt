package io.vikunja.app

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

// The system's document picker for attachments. The picked files are
// described and only the ones Dart asks for are copied, capped, into
// cache/picked under random names: a plugin that read each whole file into
// memory on the main thread would freeze or kill the app for a large one.
// Only the files of the latest pick can be copied. A provider may first
// download a file, or never answer: every call to one runs on a thread of
// its own, at most MAX_PROVIDER_CALLS at a time, with the share inbox's
// limits on describing and on a copy where nothing arrives, but none on
// opening, which may be the whole download; Dart cancels a copy the user
// gave up on, also while the files are described, which Dart is told of.
// A provider that ran out of time gets no further calls in its pick.
// Nothing picked is logged.
internal class DocumentPickerChannel(
    private val activity: Activity,
    messenger: BinaryMessenger,
    private val state: EngineState,
) : MethodChannel.MethodCallHandler {

    // A copy running on its thread may outlive the activity. The read grants
    // of picked files hold for the whole app while the activity record lives,
    // which a relaunch keeps.
    private val context: Context = activity.applicationContext
    private val channel = MethodChannel(messenger, CHANNEL)
    private val main = Handler(Looper.getMainLooper())
    private val directory = CopyDirectory(pickedDirectory())

    init {
        channel.setMethodCallHandler(this)
        purges.execute { purgeFiles(pickedDirectory(), olderThanMillis = DAY_MILLIS) }
    }

    fun detach(keepPending: Boolean) {
        channel.setMethodCallHandler(null)
        state.pick.release(keep = keepPending)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pick" -> pick(
                imagesOnly = call.argument<Boolean>("imagesOnly") == true,
                multiple = call.argument<Boolean>("multiple") != false,
                result = result,
            )
            "copy" -> {
                val uri = call.argument<String>("uri")
                val maxBytes = call.argument<Number>("maxBytes")?.toLong()
                if (uri == null || maxBytes == null) {
                    result.error("bad_arguments", null, null)
                } else {
                    startCopy(uri, maxBytes, result)
                }
            }
            "cancel" -> {
                val uris = call.argument<List<String>>("uris").orEmpty().toSet()
                state.picked = state.picked.filterNot { it.toString() in uris }.toSet()
                state.pickCopies.cancel(uris) { it.error("cancelled", null, null) }.forEach { release(it) }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun pick(imagesOnly: Boolean, multiple: Boolean, result: MethodChannel.Result) {
        if (state.pick.isPending) {
            result.error("busy", null, null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(if (imagesOnly) "image/*" else "*/*")
            .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, multiple)
        state.pick.start(result)
        try {
            activity.startActivityForResult(intent, REQUEST_PICK)
        } catch (_: ActivityNotFoundException) {
            state.pick.take()
            result.error("no_picker", null, null)
        }
    }

    // True when the result was this channel's.
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_PICK) return false
        val result = state.pick.take() ?: return true
        val uris = if (resultCode == Activity.RESULT_OK && data != null) urisOf(data) else emptyList()
        state.picked = uris.toSet()
        val pickId = state.pickCopies.newPick()
        if (uris.isNotEmpty()) channel.invokeMethod("preparing", null)
        describeWithin(
            context.contentResolver,
            uris,
            main,
            providerCalls,
            slots,
            stalled = { state.pickCopies.stall(it, pickId) },
        ) { files ->
            result.success(
                uris.mapIndexed { index, uri ->
                    files[index] ?: mapOf(
                        "uri" to uri.toString(),
                        "name" to "",
                        "size" to null,
                        "mime" to null,
                    )
                },
            )
        }
        return true
    }

    private fun urisOf(data: Intent): List<Uri> {
        val uris = LinkedHashSet<Uri>()
        data.data?.let { uris.add(it) }
        data.clipData?.let { clip ->
            for (index in 0 until clip.itemCount) {
                clip.getItemAt(index).uri?.let { uris.add(it) }
            }
        }
        return uris.filter { it.scheme == ContentResolver.SCHEME_CONTENT }
    }

    private fun startCopy(uriText: String, maxBytes: Long, result: MethodChannel.Result) {
        val uri = state.picked.firstOrNull { it.toString() == uriText }
        if (uri == null || state.pickCopies.isStalled(uri.authority) || !slots.tryTake()) {
            result.error("unreadable", null, null)
            return
        }
        val copy = state.pickCopies.start(
            uri = uriText,
            authority = uri.authority,
            job = PickedCopyJob(directory.target(), CancellationSignal()),
            started = now(),
            result = result,
        )
        providerCalls.execute {
            try {
                copy(copy, uri, maxBytes)
            } finally {
                slots.give()
            }
        }
        watch(copy)
    }

    // Stops the copy once nothing has arrived for the idle limit after its
    // provider opened the file: a read the kernel blocks never returns to the
    // copy's own check.
    private fun watch(copy: PickedCopy) {
        main.postDelayed(
            object : Runnable {
                override fun run() {
                    if (copy.stopped) return
                    if (copyOverdue(now(), copy.started, copy.lastProgress, openLimit = null, IDLE_LIMIT_MILLIS)) {
                        state.pickCopies.stall(copy.authority)
                        if (copy.answer { it.error("unreadable", null, null) }) release(copy)
                    } else {
                        main.postDelayed(this, WATCH_INTERVAL_MILLIS)
                    }
                }
            },
            WATCH_INTERVAL_MILLIS,
        )
    }

    private fun copy(copy: PickedCopy, uri: Uri, maxBytes: Long) {
        try {
            if (copy.stopped) throw CopyStoppedException()
            val size = copyArriving(
                context.contentResolver,
                uri,
                maxBytes,
                copy.job.signal,
                IDLE_LIMIT_MILLIS,
                openTarget = { directory.open(copy.job.target) { copy.stopped } },
                progressed = { copy.lastProgress = now() },
                stopped = { copy.stopped },
            )
            main.post {
                copy.answer { it.success(mapOf("path" to copy.job.target.absolutePath, "size" to size)) }
            }
        } catch (error: Exception) {
            directory.discard(copy.job.target)
            val code = if (error is TooLargeException) "too_large" else "unreadable"
            main.post { copy.answer { it.error(code, null, null) } }
        }
    }

    // A copy answered as cancelled or out of time: its file goes, and its
    // provider is told.
    private fun release(copy: PickedCopy) {
        purges.execute { directory.discard(copy.job.target) }
        providerCalls.execute { copy.job.signal.cancel() }
    }

    private fun pickedDirectory() = File(context.cacheDir, PICKED)

    companion object {
        private const val CHANNEL = "io.vikunja.app/documents"
        private const val PICKED = "picked"
        private const val REQUEST_PICK = 0x5a7f
        private const val DAY_MILLIS = 24L * 60 * 60 * 1000
        private const val MAX_PROVIDER_CALLS = 4

        private val purges = Executors.newSingleThreadExecutor()

        // A thread per call, as a provider that never answers keeps its
        // thread until its process ends.
        private val providerCalls = Executors.newCachedThreadPool { task ->
            Thread(task, "document-picker").apply { isDaemon = true }
        }

        private val slots = CallSlots(MAX_PROVIDER_CALLS)

        private fun now() = SystemClock.elapsedRealtime()
    }
}

internal class PickedCopyJob(val target: File, val signal: CancellationSignal)

internal typealias PickedCopy = DocumentPickerCopy<MethodChannel.Result, PickedCopyJob>

// One copy of a picked file, answered once on the main thread: by the copy,
// or when it is cancelled or runs out of time.
internal class DocumentPickerCopy<R : Any, J : Any>(
    val uri: String,
    val authority: String?,
    val job: J,
    val started: Long,
    private val result: R,
    private val running: MutableSet<DocumentPickerCopy<R, J>>,
) {
    // When the provider opened the file or last delivered; null before.
    @Volatile
    var lastProgress: Long? = null

    @Volatile
    var stopped = false
        private set

    fun answer(reply: (R) -> Unit): Boolean {
        if (stopped) return false
        stopped = true
        running.remove(this)
        reply(result)
        return true
    }
}

// The picker's copies still running, and the providers that ran out of time
// in the latest pick. Main thread only.
internal class DocumentPickerCopies<R : Any, J : Any> {
    private val running = mutableSetOf<DocumentPickerCopy<R, J>>()
    private val stalled = mutableSetOf<String>()
    private var pick = 0

    // Returns the pick's number: a describe Dart stopped waiting for may
    // run out of time once the next pick has begun.
    fun newPick(): Int {
        stalled.clear()
        return ++pick
    }

    fun stall(authority: String?, inPick: Int = pick) {
        if (authority != null && inPick == pick) stalled.add(authority)
    }

    fun isStalled(authority: String?) = authority != null && authority in stalled

    fun start(uri: String, authority: String?, job: J, started: Long, result: R): DocumentPickerCopy<R, J> =
        DocumentPickerCopy(uri, authority, job, started, result, running).also { running.add(it) }

    fun cancel(uris: Set<String>, reply: (R) -> Unit): List<DocumentPickerCopy<R, J>> =
        running.filter { it.uri in uris }.filter { it.answer(reply) }
}
