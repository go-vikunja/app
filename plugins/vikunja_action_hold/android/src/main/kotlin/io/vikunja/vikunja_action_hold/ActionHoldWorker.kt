package io.vikunja.vikunja_action_hold

import android.content.Context
import android.os.Build
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.OutOfQuotaPolicy
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.withTimeoutOrNull

// flutter_local_notifications' receiver returns before the action's Dart
// code runs, and Android freezes or kills a process with nothing running in
// it within seconds. WorkManager keeps a process alive while its work runs,
// so this worker stays until the action has let go of its hold.
class ActionHoldWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        ActionHolds.process.awaitReleased()
        return Result.success()
    }

    companion object {
        private const val WORK_NAME = "io.vikunja.app.action_hold"

        // Appended, so a hold that comes while a worker is ending still gets
        // one; a worker that finds nothing held ends at once. Below Android 12
        // expedited work needs a foreground notification.
        fun enqueue(context: Context) {
            val request = OneTimeWorkRequestBuilder<ActionHoldWorker>().apply {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    setExpedited(OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST)
                }
            }.build()
            WorkManager.getInstance(context).enqueueUniqueWork(WORK_NAME, ExistingWorkPolicy.APPEND_OR_REPLACE, request)
        }
    }
}

// The holds of this process by id, each with when it began. One never
// released stops counting LIMIT_MS after it began, so an action whose Dart
// side died holds no later worker.
class ActionHolds(private val now: () -> Long = { System.nanoTime() / 1_000_000 }) {
    private val ids = AtomicInteger()
    private val held = MutableStateFlow<Map<Int, Long>>(emptyMap())

    fun hold(): Int {
        val id = ids.incrementAndGet()
        val at = now()
        held.update { holds -> holds.filterValues { at - it < LIMIT_MS } + (id to at) }
        return id
    }

    fun release(id: Int) {
        held.update { it - id }
    }

    // Until nothing is held, or the latest hold began LIMIT_MS ago.
    suspend fun awaitReleased() {
        while (true) {
            val current = held.value
            val latest = current.values.maxOrNull() ?: return
            val left = latest + LIMIT_MS - now()
            if (left <= 0) return
            withTimeoutOrNull(left) { held.first { it != current } } ?: return
        }
    }

    companion object {
        // Above what an action takes: its drain of up to 20 s, the reconcile
        // and widget writes around it, the release of its sync leases and up
        // to 5 s for its crash reports to go out.
        const val LIMIT_MS = 60_000L

        val process = ActionHolds()
    }
}
