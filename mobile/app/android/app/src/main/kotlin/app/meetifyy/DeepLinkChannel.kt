package app.meetifyy

import android.content.Intent
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Native Android App Links channel (`app.meetifyy/deep_links`).
 *
 * Captures `ACTION_VIEW` `https://` intents from cold start (`onCreate`) and
 * warm/resumed launches (`onNewIntent`) and clears `intent.data` after capture so
 * activity recreation never replays a stale link.
 */
object DeepLinkChannel {
    const val NAME = "app.meetifyy/deep_links"

    private var channel: MethodChannel? = null
    private var dartReady = false
    private var pendingLink: String? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    fun register(messenger: BinaryMessenger) {
        val ch = MethodChannel(messenger, NAME)
        channel = ch
        ch.setMethodCallHandler(::onMethodCall)
    }

    fun unregister() {
        channel?.setMethodCallHandler(null)
        channel = null
        dartReady = false
    }

    fun handleIntent(intent: Intent?) {
        if (intent == null) return
        if ((intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) return
        if (intent.action != Intent.ACTION_VIEW) return
        val url = intent.dataString?.trim() ?: return
        if (!url.startsWith("https://", ignoreCase = true)) return

        intent.data = null
        val ch = channel
        if (dartReady && ch != null) {
            mainHandler.post { ch.invokeMethod("onLink", url) }
        } else {
            pendingLink = url
        }
    }

    private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "takeInitialLink" -> {
                dartReady = true
                val link = pendingLink
                pendingLink = null
                result.success(link)
            }
            else -> result.notImplemented()
        }
    }
}
