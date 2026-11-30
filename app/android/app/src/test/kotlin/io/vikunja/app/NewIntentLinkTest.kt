package io.vikunja.app

import org.junit.Assert.assertEquals
import org.junit.Test

class NewIntentLinkTest {
    @Test
    fun `a link reaches the plugins without it, then the router`() {
        assertEquals(
            listOf("forward without(tap)", "push vikunja-io.vikunja.app://task/12"),
            deliver(link = "vikunja-io.vikunja.app://task/12"),
        )
    }

    @Test
    fun `an intent without a link reaches the plugins as it came and routes nothing`() {
        assertEquals(listOf("forward tap"), deliver(link = null))
    }

    private fun deliver(link: String?): List<String> {
        val steps = mutableListOf<String>()
        NewIntentLink.deliver(
            intent = "tap",
            link = { link },
            withoutLink = { "without($it)" },
            forward = { steps.add("forward $it") },
            push = { steps.add("push $it") },
        )
        return steps
    }
}
