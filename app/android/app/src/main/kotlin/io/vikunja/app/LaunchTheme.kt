package io.vikunja.app

import android.content.res.Resources

// Android 12's splash screen theme, which the system keeps for the starts
// that follow: the app's own theme rather than the system's dark mode.
internal object LaunchTheme {
    // Resources.ID_NULL puts back the manifest's LaunchTheme, which follows
    // the system.
    fun styleOf(theme: String?): Int? = when (theme) {
        "light" -> R.style.LightLaunchTheme
        "dark" -> R.style.DarkLaunchTheme
        "system" -> Resources.ID_NULL
        else -> null
    }

    // The system holds the theme only in memory until it saves its package
    // settings for some other change, so a restart before that loses it: each
    // start tells it again, the same theme too, with no record of what was
    // told. False for a theme that names no style.
    fun tell(theme: String?, splashScreen: (Int) -> Unit): Boolean {
        val style = styleOf(theme) ?: return false
        splashScreen(style)
        return true
    }
}
