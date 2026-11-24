package app.meetifyy

import android.Manifest
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Native Android FCM & notification permission channel (`app.meetifyy/push`).
 *
 * Mirrors the Capacitor app's `PushSupportPlugin` and `PUSH_CHANNELS` contract:
 * - Guards Firebase SDK access behind `google_app_id` resource detection so builds
 *   without `google-services.json` (e.g. before `app.meetifyy.flutter.dev` is added
 *   to Firebase) degrade cleanly to `unsupported` without crashing.
 * - Creates the four permanent notification channels (`messages`, `social`,
 *   `activity`, `community`) with `VISIBILITY_PRIVATE`.
 * - Captures notification tap payloads from cold-start / warm intents (`{ v, t, ... }`)
 *   and strips `t` from the intent extras once read to avoid replay on recreate.
 */
object PushChannel {
    const val NAME = "app.meetifyy/push"
    private const val PERMISSION_REQUEST_CODE = 6002
    private const val PREFS_NAME = "meetifyy_push_prefs"
    private const val KEY_PERMISSION_ASKED = "permission_asked"

    private var activity: Activity? = null
    private var channel: MethodChannel? = null
    private var dartReady = false
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingTap: Map<String, String>? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    fun register(host: Activity, messenger: BinaryMessenger) {
        activity = host
        val ch = MethodChannel(messenger, NAME)
        channel = ch
        ch.setMethodCallHandler(::onMethodCall)
    }

    fun unregister() {
        channel?.setMethodCallHandler(null)
        channel = null
        dartReady = false
        pendingPermissionResult = null
        activity = null
    }

    fun handleIntent(intent: Intent?) {
        if (intent == null) return
        if ((intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) return
        val extras = intent.extras ?: return
        val rawType = extras.getString("t")?.trim()
        if (rawType.isNullOrEmpty()) return

        val payload = buildMap {
            for (key in extras.keySet()) {
                @Suppress("DEPRECATION")
                val value = extras.get(key) as? String
                if (value != null) put(key, value)
            }
        }
        // Remove the discriminant so recreated/re-delivered intents do not replay.
        intent.removeExtra("t")
        if (payload.isEmpty()) return

        val ch = channel
        if (dartReady && ch != null) {
            mainHandler.post { ch.invokeMethod("onNotificationTap", payload) }
        } else {
            pendingTap = payload
        }
    }

    fun notifyTokenRefresh(token: String) {
        val trimmed = token.trim()
        if (trimmed.isEmpty()) return
        val ch = channel ?: return
        mainHandler.post { ch.invokeMethod("onTokenRefresh", trimmed) }
    }

    fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != PERMISSION_REQUEST_CODE) return false
        val res = pendingPermissionResult
        pendingPermissionResult = null
        val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        if (granted) {
            res?.success("granted")
        } else {
            val act = activity
            val canAskAgain = act != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                ActivityCompat.shouldShowRequestPermissionRationale(act, Manifest.permission.POST_NOTIFICATIONS)
            res?.success(if (canAskAgain) "prompt" else "denied")
        }
        return true
    }

    private fun isConfigured(context: Context): Boolean {
        val id = context.resources.getIdentifier("google_app_id", "string", context.packageName)
        if (id == 0) return false
        return try {
            context.getString(id).trim().isNotEmpty()
        } catch (_: Exception) {
            false
        }
    }

    private fun getPermissionStatus(act: Activity): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            return if (NotificationManagerCompat.from(act).areNotificationsEnabled()) {
                "granted"
            } else {
                "denied"
            }
        }
        val granted = ContextCompat.checkSelfPermission(act, Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        if (granted) return "granted"
        if (ActivityCompat.shouldShowRequestPermissionRationale(act, Manifest.permission.POST_NOTIFICATIONS)) {
            return "prompt"
        }
        val asked = act.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getBoolean(KEY_PERMISSION_ASKED, false)
        return if (asked) "denied" else "prompt"
    }

    private fun ensureChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        val specs = listOf(
            Triple("messages", "Messages", Pair("Direct and group messages", NotificationManager.IMPORTANCE_HIGH)),
            Triple("social", "Likes, comments and follows", Pair("Activity on your posts and profile", NotificationManager.IMPORTANCE_DEFAULT)),
            Triple("activity", "Activities", Pair("Invites and people joining your activities", NotificationManager.IMPORTANCE_DEFAULT)),
            Triple("community", "Communities", Pair("People joining or asking to join your communities", NotificationManager.IMPORTANCE_DEFAULT)),
        )
        val channels = specs.map { (id, name, descAndImportance) ->
            NotificationChannel(id, name, descAndImportance.second).apply {
                description = descAndImportance.first
                lockscreenVisibility = Notification.VISIBILITY_PRIVATE
                setShowBadge(true)
            }
        }
        nm.createNotificationChannels(channels)
    }

    private fun openNotificationSettings(context: Context) {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
            }
        } else {
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = Uri.parse("package:${context.packageName}")
            }
        }
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            context.startActivity(intent)
        } catch (_: Exception) {
        }
    }

    private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val act = activity
        if (act == null) {
            result.error("NO_ACTIVITY", "PushChannel requires an active Activity", null)
            return
        }
        when (call.method) {
            "isConfigured" -> result.success(isConfigured(act))
            "getPermissionStatus" -> result.success(getPermissionStatus(act))
            "requestPermission" -> {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                    result.success(getPermissionStatus(act))
                    return
                }
                if (ContextCompat.checkSelfPermission(act, Manifest.permission.POST_NOTIFICATIONS) ==
                    PackageManager.PERMISSION_GRANTED
                ) {
                    result.success("granted")
                    return
                }
                if (pendingPermissionResult != null) {
                    result.success(getPermissionStatus(act))
                    return
                }
                act.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                    .edit()
                    .putBoolean(KEY_PERMISSION_ASKED, true)
                    .apply()
                pendingPermissionResult = result
                ActivityCompat.requestPermissions(
                    act,
                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                    PERMISSION_REQUEST_CODE,
                )
            }
            "ensureChannels" -> {
                ensureChannels(act)
                result.success(null)
            }
            "getToken" -> {
                if (!isConfigured(act)) {
                    result.success(null)
                    return
                }
                try {
                    if (FirebaseApp.getApps(act).isEmpty()) {
                        FirebaseApp.initializeApp(act)
                    }
                    val messaging = FirebaseMessaging.getInstance()
                    messaging.isAutoInitEnabled = true
                    messaging.token.addOnCompleteListener { task ->
                        if (task.isSuccessful) {
                            result.success(task.result)
                        } else {
                            Log.w("PushChannel", "FCM getToken failed", task.exception)
                            result.success(null)
                        }
                    }
                } catch (e: Throwable) {
                    Log.w("PushChannel", "FCM getToken threw", e)
                    result.success(null)
                }
            }
            "deleteToken" -> {
                if (!isConfigured(act)) {
                    result.success(null)
                    return
                }
                try {
                    val messaging = FirebaseMessaging.getInstance()
                    messaging.isAutoInitEnabled = false
                    messaging.deleteToken().addOnCompleteListener {
                        result.success(null)
                    }
                } catch (_: Throwable) {
                    result.success(null)
                }
            }
            "clearDelivered" -> {
                val nm = act.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                nm?.cancelAll()
                result.success(null)
            }
            "openSettings" -> {
                openNotificationSettings(act)
                result.success(null)
            }
            "takeInitialTap" -> {
                dartReady = true
                val tap = pendingTap
                pendingTap = null
                result.success(tap)
            }
            else -> result.notImplemented()
        }
    }
}
