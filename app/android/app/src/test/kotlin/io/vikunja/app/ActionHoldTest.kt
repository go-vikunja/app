package io.vikunja.app

import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.vikunja.vikunja_action_hold.ActionHolds
import io.vikunja.vikunja_action_hold.answerHold
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.yield
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

class ActionHoldTest {
    private var clock = 0L
    private val holds = ActionHolds { clock }
    private val result = RecordingResult()
    private var workers = 0

    @Test
    fun `nothing held ends the wait at once`() {
        runBlocking { withTimeout(1_000) { holds.awaitReleased() } }
    }

    @Test
    fun `waits while a hold is held and ends when it is released`() {
        runBlocking {
            val id = holds.hold()
            val waiting = async { holds.awaitReleased() }
            yield()
            assertFalse(waiting.isCompleted)

            holds.release(id)
            withTimeout(1_000) { waiting.await() }
        }
    }

    @Test
    fun `waits for every hold`() {
        runBlocking {
            val first = holds.hold()
            val second = holds.hold()
            val waiting = async { holds.awaitReleased() }
            yield()
            holds.release(first)
            yield()
            assertFalse(waiting.isCompleted)

            holds.release(second)
            withTimeout(1_000) { waiting.await() }
        }
    }

    @Test
    fun `gives up a minute after the latest hold`() {
        runBlocking {
            holds.hold()
            clock = 50_000
            holds.hold()
            clock = ActionHolds.LIMIT_MS
            assertNull(withTimeoutOrNull(200) { holds.awaitReleased() })

            clock = 50_000 + ActionHolds.LIMIT_MS
            withTimeout(1_000) { holds.awaitReleased() }
        }
    }

    @Test
    fun `a hold that was never released stops counting after a minute`() {
        runBlocking {
            holds.hold()
            clock = ActionHolds.LIMIT_MS
            val id = holds.hold()
            holds.release(id)

            withTimeout(1_000) { holds.awaitReleased() }
        }
    }

    @Test
    fun `the channel holds, queues the worker and releases the id it answered`() {
        answerHold(MethodCall("hold", null), result, holds) { workers++ }

        assertEquals(1, workers)
        val id = result.answers.single()[1] as Int
        runBlocking { assertNull(withTimeoutOrNull(200) { holds.awaitReleased() }) }

        answerHold(MethodCall("release", mapOf("id" to id)), result, holds) { workers++ }

        assertEquals(1, workers)
        assertEquals(listOf("success", null), result.answers.last())
        runBlocking { withTimeout(1_000) { holds.awaitReleased() } }
    }

    @Test
    fun `a worker that cannot be queued leaves nothing held`() {
        answerHold(MethodCall("hold", null), result, holds) { throw IllegalStateException() }

        assertEquals(listOf(listOf<Any?>("error", "work")), result.answers)
        runBlocking { withTimeout(1_000) { holds.awaitReleased() } }
    }

    @Test
    fun `a release without an id releases nothing`() {
        holds.hold()

        answerHold(MethodCall("release", emptyMap<String, Any>()), result, holds) { workers++ }

        assertEquals(listOf(listOf<Any?>("error", "argument")), result.answers)
        runBlocking { assertNull(withTimeoutOrNull(200) { holds.awaitReleased() }) }
    }

    @Test
    fun `answers other methods as not implemented`() {
        answerHold(MethodCall("flush", null), result, holds) { workers++ }

        assertEquals(0, workers)
        assertEquals(listOf(listOf<Any?>("notImplemented")), result.answers)
    }

    private class RecordingResult : MethodChannel.Result {
        val answers = mutableListOf<List<Any?>>()

        override fun success(result: Any?) {
            answers.add(listOf("success", result))
        }

        override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
            answers.add(listOf("error", errorCode))
        }

        override fun notImplemented() {
            answers.add(listOf("notImplemented"))
        }
    }
}
