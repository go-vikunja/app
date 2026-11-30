package io.vikunja.app

import android.content.ContentResolver
import android.net.Uri
import android.os.CancellationSignal
import android.os.Handler
import android.os.SystemClock
import android.provider.OpenableColumns
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import android.system.StructPollfd
import java.io.File
import java.io.FileDescriptor
import java.io.FileOutputStream
import java.io.IOException
import java.io.OutputStream
import java.util.UUID
import java.util.concurrent.Executor
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReferenceArray

// Files other apps hand over by content URI, for shares and the document
// picker: what the provider says about them, and copies capped at a size,
// read in small pieces. Both run on a background thread; neither logs
// anything about the file.

// A provider's time to describe a file, counted from its previous answer.
internal const val DESCRIBE_LIMIT_MILLIS = 10_000L

// How long a copy may go without a byte once its file is open.
internal const val IDLE_LIMIT_MILLIS = 30_000L

internal const val WATCH_INTERVAL_MILLIS = 5_000L

// openLimit null: opening may take as long as it takes.
internal fun copyOverdue(now: Long, started: Long, lastProgress: Long?, openLimit: Long?, idleLimit: Long) =
    if (lastProgress == null) {
        openLimit != null && now - started >= openLimit
    } else {
        now - lastProgress >= idleLimit
    }

internal fun describeOverdue(now: Long, lastAnswer: Long, limit: Long) = now - lastAnswer >= limit

class TooLargeException : IOException()

// Nothing arrived for the idle limit.
class StalledException : IOException()

class CopyStoppedException : IOException()

fun describeContent(
    resolver: ContentResolver,
    uri: Uri,
    signal: CancellationSignal? = null,
): Map<String, Any?> {
    var name: String? = null
    var size: Long? = null
    try {
        resolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
            null,
            null,
            null,
            signal,
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                val nameColumn = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (nameColumn >= 0 && !cursor.isNull(nameColumn)) {
                    name = cursor.getString(nameColumn)
                }
                val sizeColumn = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (sizeColumn >= 0 && !cursor.isNull(sizeColumn)) {
                    size = cursor.getLong(sizeColumn).takeIf { it >= 0 }
                }
            }
        }
    } catch (_: Exception) {
        // A provider that refuses the query still serves the bytes.
    }
    val mime = try {
        resolver.getType(uri)
    } catch (_: Exception) {
        null
    }
    return mapOf(
        "uri" to uri.toString(),
        "name" to (name ?: ""),
        "size" to size,
        "mime" to mime,
    )
}

// What the providers say about the files, as far as each answers within
// DESCRIBE_LIMIT_MILLIS of the previous answer. Called and answered on
// [main]; the calls run in one of [slots] on [calls], and without a free
// slot none is made. [reply] gets null for a file without an answer, after
// [stalled] got the authority of the provider that ran out of time.
internal fun describeWithin(
    resolver: ContentResolver,
    uris: List<Uri>,
    main: Handler,
    calls: Executor,
    slots: CallSlots,
    stalled: (String) -> Unit,
    reply: (List<Map<String, Any?>?>) -> Unit,
) {
    val files = AtomicReferenceArray<Map<String, Any?>>(uris.size)
    val signal = CancellationSignal()
    val answered = AtomicBoolean(false)
    val lastAnswer = AtomicLong(SystemClock.elapsedRealtime())
    val describing = AtomicInteger(-1)
    lateinit var watch: Runnable
    val finish = Runnable {
        if (!answered.compareAndSet(false, true)) return@Runnable
        main.removeCallbacks(watch)
        signal.cancel()
        reply(List(uris.size) { index -> files.get(index) })
    }
    watch = object : Runnable {
        override fun run() {
            val now = SystemClock.elapsedRealtime()
            val last = lastAnswer.get()
            if (!describeOverdue(now, last, DESCRIBE_LIMIT_MILLIS)) {
                main.postDelayed(this, DESCRIBE_LIMIT_MILLIS - (now - last))
                return
            }
            uris.getOrNull(describing.get())?.authority?.let(stalled)
            finish.run()
        }
    }
    if (uris.isEmpty() || !slots.tryTake()) {
        finish.run()
        return
    }
    calls.execute {
        try {
            for ((index, uri) in uris.withIndex()) {
                if (answered.get()) return@execute
                describing.set(index)
                files.set(index, describeContent(resolver, uri, signal))
                lastAnswer.set(SystemClock.elapsedRealtime())
            }
            main.post(finish)
        } finally {
            slots.give()
        }
    }
    main.postDelayed(watch, DESCRIBE_LIMIT_MILLIS)
}

// For a file another app sends, which may never deliver it: [signal]
// calls off the opening, and the copy gives up when nothing arrives for
// idleMillis or once [stopped]; [progressed] is told when the provider has
// opened the file and after each arrival. The caller owns the target
// and deletes it if the copy fails.
fun copyArriving(
    resolver: ContentResolver,
    uri: Uri,
    maxBytes: Long,
    signal: CancellationSignal,
    idleMillis: Long,
    openTarget: () -> OutputStream,
    progressed: () -> Unit,
    stopped: () -> Boolean,
): Long {
    val descriptor = resolver.openAssetFileDescriptor(uri, "r", signal)
        ?: throw IOException("no descriptor")
    descriptor.use { file ->
        progressed()
        if (stopped()) throw CopyStoppedException()
        val fd = file.fileDescriptor
        return file.createInputStream().use { source ->
            openTarget().use { sink ->
                copyWhileArriving(
                    waitReadable = { millis -> isReadable(fd, millis) },
                    read = { buffer -> source.read(buffer) },
                    sink = sink,
                    maxBytes = maxBytes,
                    idleMillis = idleMillis,
                    stopped = stopped,
                    progressed = progressed,
                )
            }
        }
    }
}

// The copy loop of copyArriving: waitReadable waits up to the given
// milliseconds for something to read and says whether it came, read reads
// what is there (-1 at the end). A regular or FUSE descriptor always counts
// as readable, so a read blocked in the kernel is caught only by the
// caller's own watch on [progressed].
internal fun copyWhileArriving(
    waitReadable: (Int) -> Boolean,
    read: (ByteArray) -> Int,
    sink: OutputStream,
    maxBytes: Long,
    idleMillis: Long,
    stopped: () -> Boolean,
    progressed: () -> Unit = {},
    now: () -> Long = { System.nanoTime() / 1_000_000 },
): Long {
    val buffer = ByteArray(COPY_BUFFER_BYTES)
    var copied = 0L
    var lastArrival = now()
    while (true) {
        if (stopped()) throw CopyStoppedException()
        val read = if (waitReadable(WAIT_SLICE_MILLIS)) read(buffer) else 0
        if (read < 0) return copied
        if (read == 0) {
            if (now() - lastArrival >= idleMillis) throw StalledException()
            continue
        }
        lastArrival = now()
        progressed()
        copied += read
        if (copied > maxBytes) throw TooLargeException()
        sink.write(buffer, 0, read)
    }
}

private fun isReadable(fd: FileDescriptor, millis: Int): Boolean {
    val poll = StructPollfd().apply {
        this.fd = fd
        events = OsConstants.POLLIN.toShort()
    }
    return try {
        Os.poll(arrayOf(poll), millis) > 0
    } catch (error: ErrnoException) {
        if (error.errno == OsConstants.EINTR) false else throw IOException(error)
    }
}

fun randomFileName(): String = UUID.randomUUID().toString().replace("-", "")

// Where copies go under random names. Open and unlink are ordered so a
// stopped worker cannot recreate a file after cancellation or cleanup,
// even if its provider answers late.
internal class CopyDirectory(private val directory: File) {
    fun target(): File = File(directory, randomFileName())

    @Synchronized
    fun open(target: File, stopped: () -> Boolean): FileOutputStream {
        if (stopped()) throw CopyStoppedException()
        directory.mkdirs()
        return FileOutputStream(target)
    }

    @Synchronized
    fun discard(target: File) {
        target.delete()
    }

    @Synchronized
    fun purge() {
        directory.deleteRecursively()
    }
}

// At most max calls out at a time; a call stuck in a provider keeps its
// slot until the provider answers.
internal class CallSlots(private val max: Int) {
    private val taken = AtomicInteger(0)

    fun tryTake(): Boolean {
        if (taken.incrementAndGet() <= max) return true
        taken.decrementAndGet()
        return false
    }

    fun give() {
        taken.decrementAndGet()
    }
}

// Every file in the directory, or only the ones older than olderThanMillis.
fun purgeFiles(directory: File, olderThanMillis: Long = 0) {
    val cutoff = System.currentTimeMillis() - olderThanMillis
    directory.listFiles()?.forEach { file ->
        if (olderThanMillis == 0L || file.lastModified() < cutoff) file.delete()
    }
}

private const val COPY_BUFFER_BYTES = 64 * 1024
private const val WAIT_SLICE_MILLIS = 250
