package io.vikunja.app.widgets

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

// The app formats the widgets' due times and day words in the zone of its
// last publish, so a new zone needs the Dart side to write them again.
class WidgetTimeZoneReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_TIMEZONE_CHANGED) return
        try {
            if (placedListWidgets(context).isNotEmpty()) WidgetActionsWorker.enqueue(context, publish = true)
        } catch (error: RuntimeException) {
            Log.w(TAG, "Could not publish the widgets in the new time zone: ${error.javaClass.simpleName}")
        }
    }

    private companion object {
        const val TAG = "VikunjaWidgets"
    }
}
