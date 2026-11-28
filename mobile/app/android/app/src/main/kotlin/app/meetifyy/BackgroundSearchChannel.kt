package app.meetifyy

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * `app.meetifyy/background_search`: Dart starts and stops
 * [BackgroundSearchService]; the notification's Stop comes back as
 * `onStopRequested`.
 */
object BackgroundSearchChannel : MethodChannel.MethodCallHandler {
    private const val CHANNEL = "app.meetifyy/background_search"

    private var channel: MethodChannel? = null
    private var context: Context? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    fun register(context: Context, messenger: BinaryMessenger) {
        this.context = context.applicationContext
        channel = MethodChannel(messenger, CHANNEL).also { it.setMethodCallHandler(this) }
    }

    fun unregister() {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    fun notifyStopRequested() {
        mainHandler.post { channel?.invokeMethod("onStopRequested", null) }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val ctx = context
        if (ctx == null) {
            result.success(false)
            return
        }
        when (call.method) {
            "start" -> {
                val text = call.argument<String>("text") ?: "Searching for a match..."
                try {
                    BackgroundSearchService.start(ctx, text)
                    result.success(true)
                } catch (_: Exception) {
                    // Android 12+ refuses a foreground-service start from the
                    // background; the next start from the foreground works.
                    result.success(false)
                }
            }
            "stop" -> {
                BackgroundSearchService.stop(ctx)
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }
}
