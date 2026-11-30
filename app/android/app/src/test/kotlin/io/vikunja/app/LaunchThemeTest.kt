package io.vikunja.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LaunchThemeTest {
    @Test
    fun `Light and Dark each name their own launch theme`() {
        assertEquals(R.style.LightLaunchTheme, LaunchTheme.styleOf("light"))
        assertEquals(R.style.DarkLaunchTheme, LaunchTheme.styleOf("dark"))
        assertNotEquals(R.style.LightLaunchTheme, R.style.DarkLaunchTheme)
        assertNotEquals(0, R.style.LightLaunchTheme)
        assertNotEquals(0, R.style.DarkLaunchTheme)
    }

    @Test
    fun `System resets to the manifest's theme with Resources ID_NULL`() {
        assertEquals(0, LaunchTheme.styleOf("system"))
    }

    @Test
    fun `anything else names no theme`() {
        assertNull(LaunchTheme.styleOf(null))
        assertNull(LaunchTheme.styleOf("purple"))
        assertNull(LaunchTheme.styleOf("Dark"))
    }

    @Test
    fun `each start tells the system its theme, the one it told before too`() {
        val told = mutableListOf<Int>()

        for (theme in listOf("dark", "dark", "system", "system", "light")) {
            assertTrue(LaunchTheme.tell(theme) { told += it })
        }

        assertEquals(
            listOf(
                R.style.DarkLaunchTheme,
                R.style.DarkLaunchTheme,
                0,
                0,
                R.style.LightLaunchTheme,
            ),
            told,
        )
    }

    @Test
    fun `a theme that names no style tells the system nothing`() {
        val told = mutableListOf<Int>()

        assertFalse(LaunchTheme.tell(null) { told += it })
        assertFalse(LaunchTheme.tell("Dark") { told += it })

        assertEquals(emptyList<Int>(), told)
    }
}
