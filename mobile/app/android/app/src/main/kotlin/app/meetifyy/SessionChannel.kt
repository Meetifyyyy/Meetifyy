package app.meetifyy

import android.content.Context
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

/**
 * `app.meetifyy/session`, served on a background task queue so its replies
 * never wait for the main thread, which is busiest while the app starts
 * (lib/core/session/session_vault.dart).
 *
 *  launch() -> {theme, session, profile, version}   what the first frame needs
 *  read({slot}) -> String?
 *  write({slot, value})                               committed before it returns
 *  delete({slot})
 *  prove({subject}) -> String                         signed by this phone (DeviceKey)
 */
object SessionChannel {
    const val NAME = "app.meetifyy/session"

    fun register(context: Context, messenger: BinaryMessenger) {
        val app = context.applicationContext
        val queue = messenger.makeBackgroundTaskQueue()
        MethodChannel(messenger, NAME, StandardMethodCodec.INSTANCE, queue).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "launch" -> {
                        val values = SessionVault.launchValues(app)
                        result.success(
                            mapOf(
                                "theme" to SystemUiTheme.savedMode(app),
                                "session" to values[SessionVault.SESSION],
                                "profile" to values[SessionVault.PROFILE],
                                "version" to versionName(app),
                                "cacheDir" to app.cacheDir.absolutePath,
                                "filesDir" to app.filesDir.absolutePath,
                            ),
                        )
                    }
                    "read" -> result.success(SessionVault.read(app, slot(call.argument("slot"))))
                    "write" -> {
                        val value = call.argument<String>("value") ?: throw IllegalArgumentException("write needs a value")
                        SessionVault.write(app, slot(call.argument("slot")), value)
                        result.success(null)
                    }
                    "delete" -> {
                        SessionVault.delete(app, slot(call.argument("slot")))
                        result.success(null)
                    }
                    "prove" -> {
                        val subject = call.argument<String>("subject") ?: throw IllegalArgumentException("prove needs a subject")
                        result.success(DeviceKey.prove(app, subject))
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Exception) {
                result.error("vault", error.message ?: error.javaClass.simpleName, null)
            }
        }
    }

    fun unregister(messenger: BinaryMessenger) {
        MethodChannel(messenger, NAME).setMethodCallHandler(null)
    }

    private fun slot(value: String?): String {
        require(value != null && value in SessionVault.SLOTS) { "Unknown slot" }
        return value
    }

    private fun versionName(context: Context): String? = try {
        val info = if (Build.VERSION.SDK_INT >= 33) {
            context.packageManager.getPackageInfo(context.packageName, android.content.pm.PackageManager.PackageInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION")
            context.packageManager.getPackageInfo(context.packageName, 0)
        }
        info.versionName
    } catch (_: Exception) {
        null
    }
}
