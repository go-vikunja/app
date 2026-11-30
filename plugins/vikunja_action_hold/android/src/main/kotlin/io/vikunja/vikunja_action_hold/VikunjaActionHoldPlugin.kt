package io.vikunja.vikunja_action_hold

import android.content.Context
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Registered on every engine, so the one flutter_local_notifications starts
 * for the notification actions reaches it. The holds are the process's, as
 * the worker that waits for them runs outside any engine.
 */
class VikunjaActionHoldPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private var channel: MethodChannel? = null
    private lateinit var context: Context

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).also { it.setMethodCallHandler(this) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        answerHold(call, result, ActionHolds.process) { ActionHoldWorker.enqueue(context) }
    }

    private companion object {
        const val CHANNEL = "io.vikunja.vikunja_action_hold"
    }
}

// Apart from the plugin, so the app's JVM tests run it. The hold is counted
// before the worker is queued, so the worker never finds it missing.
fun answerHold(call: MethodCall, result: MethodChannel.Result, holds: ActionHolds, startWorker: () -> Unit) {
    when (call.method) {
        "hold" -> {
            val id = holds.hold()
            try {
                startWorker()
            } catch (error: Exception) {
                holds.release(id)
                result.error("work", error.javaClass.simpleName, null)
                return
            }
            result.success(id)
        }
        "release" -> {
            val id = call.argument<Int>("id")
            if (id == null) {
                result.error("argument", "id is missing", null)
                return
            }
            holds.release(id)
            result.success(null)
        }
        else -> result.notImplemented()
    }
}
