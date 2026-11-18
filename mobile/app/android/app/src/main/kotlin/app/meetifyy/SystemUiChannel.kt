package app.meetifyy

import android.app.Activity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Dart ↔ native bridge for what only the native launch path can do: remember
 * the theme choice where the next cold start's splash can read it.
 *
 * Methods:
 *  getThemeMode() -> "light" | "dark" | "system"
 *  setThemeMode(mode: String) -> null
 *  fullyDrawn(what: String) -> null: the first screen shows its real content
 *    (Activity.reportFullyDrawn, time to full display in Android vitals)
 *
 * System bar colours are never set natively (the page paints under transparent
 * bars); icon brightness is set from Dart with SystemChrome.
 */
object SystemUiChannel {
    const val NAME = "app.meetifyy/system_ui"

    fun register(activity: Activity, messenger: BinaryMessenger) {
        val context = activity.applicationContext
        MethodChannel(messenger, NAME).setMethodCallHandler { call, result ->
            when (call.method) {
                "getThemeMode" -> result.success(SystemUiTheme.savedMode(context))
                "setThemeMode" -> {
                    val mode = call.arguments as? String
                    if (mode == null) {
                        result.error("bad_args", "setThemeMode expects a String", null)
                    } else {
                        SystemUiTheme.saveMode(context, mode)
                        result.success(null)
                    }
                }
                "fullyDrawn" -> {
                    activity.reportFullyDrawn()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun unregister(messenger: BinaryMessenger) {
        MethodChannel(messenger, NAME).setMethodCallHandler(null)
    }
}
