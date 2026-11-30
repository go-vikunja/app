package io.vikunja.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DocumentPickerCopiesTest {
    private val answers = mutableListOf<String>()

    private fun DocumentPickerCopies<String, Unit>.start(uri: String, authority: String?) =
        start(uri, authority, job = Unit, started = 0, result = uri)

    @Test
    fun `a cancel answers each running copy of its files once, and one that ends afterwards answers no more`() {
        val copies = DocumentPickerCopies<String, Unit>()
        val first = copies.start("content://a/1", "a")
        val second = copies.start("content://a/2", "a")
        val other = copies.start("content://b/3", "b")

        val cancelled = copies.cancel(setOf("content://a/1", "content://a/2", "content://a/9")) {
            answers.add("$it cancelled")
        }

        assertEquals(listOf(first, second), cancelled)
        assertEquals(listOf("content://a/1 cancelled", "content://a/2 cancelled"), answers)
        assertTrue(first.stopped)
        assertFalse(first.answer { answers.add("$it copied") })
        assertFalse(other.stopped)
        assertTrue(other.answer { answers.add("$it copied") })
        assertEquals("content://b/3 copied", answers.last())
        assertEquals(3, answers.size)
    }

    @Test
    fun `a copy answered already is no longer cancelled`() {
        val copies = DocumentPickerCopies<String, Unit>()
        val copy = copies.start("content://a/1", "a")
        assertTrue(copy.answer { answers.add("$it unreadable") })

        assertTrue(copies.cancel(setOf("content://a/1")) { answers.add("$it cancelled") }.isEmpty())
        assertEquals(listOf("content://a/1 unreadable"), answers)
    }

    @Test
    fun `a provider that ran out of time stays stalled until the next pick`() {
        val copies = DocumentPickerCopies<String, Unit>()

        copies.stall("slow")
        copies.stall(null)

        assertTrue(copies.isStalled("slow"))
        assertFalse(copies.isStalled("fast"))
        assertFalse(copies.isStalled(null))
        copies.newPick()
        assertFalse(copies.isStalled("slow"))
    }

    @Test
    fun `a describe of an earlier pick that runs out of time stalls nothing in the next one`() {
        val copies = DocumentPickerCopies<String, Unit>()
        val earlier = copies.newPick()
        val latest = copies.newPick()

        copies.stall("slow", earlier)
        assertFalse(copies.isStalled("slow"))
        copies.stall("slow", latest)
        assertTrue(copies.isStalled("slow"))
    }
}
