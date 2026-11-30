package io.vikunja.app

// Since Flutter 3.50 the embedding routes a new intent's link in release
// builds only when the app itself started the activity or the link matches an
// intent filter of the activity. The launcher usually starts MainActivity,
// which has no such filter, so the task links, widget links and hand-overs
// that reach the running app would be dropped. MainActivity routes them
// itself, as keepEngine does on a cold start, and the embedding never sees
// the link, so that debug builds do not route it twice.
internal object NewIntentLink {
    fun <I> deliver(
        intent: I,
        link: (I) -> String?,
        withoutLink: (I) -> I,
        forward: (I) -> Unit,
        push: (String) -> Unit,
    ) {
        val route = link(intent)
        forward(if (route == null) intent else withoutLink(intent))
        route?.let(push)
    }
}
