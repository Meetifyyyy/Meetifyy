package app.meetifyy

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.util.Log
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.util.concurrent.Executors

/**
 * Instagram's "Add to Story" composer (`app.meetifyy/instagram_stories`),
 * ported from the Capacitor app's InstagramStoriesPlugin.java.
 *
 *  - `isAvailable` → Boolean: whether Instagram can take a story.
 *  - `share` {appId, png (bytes), top, bottom} → null once Instagram's
 *    composer is launched. The card is the sticker layer (a transparent PNG
 *    the person can move and resize); top and bottom are the `#RRGGBB`
 *    colours Instagram paints its background gradient between.
 *
 * Error codes, as the Capacitor plugin's: MISSING_APP_ID, INVALID_ASSET,
 * INSTAGRAM_NOT_INSTALLED, FILE_ERROR, LAUNCH_FAILED.
 *
 * The card is staged in cache/instagram-stories (the only folder the
 * FileProvider exposes) and handed over with a one-off read grant; staged
 * cards older than ten minutes are deleted on every share and at start.
 */
object InstagramStoriesChannel {
    const val NAME = "app.meetifyy/instagram_stories"

    private const val TAG = "InstagramStories"
    private const val INSTAGRAM_PACKAGE = "com.instagram.android"
    private const val ACTION_ADD_TO_STORY = "com.instagram.share.ADD_TO_STORY"
    private const val MIME_PNG = "image/png"
    private const val CACHE_DIR = "instagram-stories"
    private const val MAX_ASSET_BYTES = 12 * 1024 * 1024
    private const val STALE_AFTER_MS = 10 * 60 * 1000L
    private val HEX_COLOUR = Regex("^#[0-9A-Fa-f]{6}$")
    private val APP_ID = Regex("^[0-9]{5,20}$")

    private var channel: MethodChannel? = null
    private var activity: Activity? = null
    private val io = Executors.newSingleThreadExecutor { r -> Thread(r, "meetifyy-ig-stories") }

    fun register(activity: Activity, messenger: BinaryMessenger) {
        this.activity = activity
        val ch = MethodChannel(messenger, NAME)
        channel = ch
        ch.setMethodCallHandler(::onMethodCall)
        io.execute { cleanUp(activity) }
    }

    fun unregister() {
        channel?.setMethodCallHandler(null)
        channel = null
        activity = null
    }

    private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val host = activity
        when (call.method) {
            "isAvailable" -> result.success(host != null && resolves(host, buildIntent(null)))
            "share" -> {
                if (host == null) return result.error("LAUNCH_FAILED", "The app is not in the foreground", null)
                share(host, call, result)
            }
            else -> result.notImplemented()
        }
    }

    private fun share(host: Activity, call: MethodCall, result: MethodChannel.Result) {
        val appId = call.argument<String>("appId").orEmpty()
        if (!APP_ID.matches(appId)) {
            return result.error("MISSING_APP_ID", "Instagram Stories is not configured for this build", null)
        }
        val png = call.argument<ByteArray>("png") ?: ByteArray(0)
        if (!isPng(png) || png.size > MAX_ASSET_BYTES) {
            return result.error("INVALID_ASSET", "The story card was not a usable PNG", null)
        }
        if (!resolves(host, buildIntent(null))) {
            return result.error("INSTAGRAM_NOT_INSTALLED", "Instagram is not installed", null)
        }
        val top = colourOr(call.argument("top"), "#1D4ED8")
        val bottom = colourOr(call.argument("bottom"), "#0F172A")

        io.execute {
            val uri: Uri = try {
                cleanUp(host)
                val file = writeCard(host, png)
                FileProvider.getUriForFile(host, "${host.packageName}.fileprovider", file)
            } catch (e: IOException) {
                Log.w(TAG, "could not stage the story card", e)
                return@execute host.runOnUiThread { result.error("FILE_ERROR", "The story card could not be prepared", null) }
            } catch (e: IllegalArgumentException) {
                Log.w(TAG, "could not stage the story card", e)
                return@execute host.runOnUiThread { result.error("FILE_ERROR", "The story card could not be prepared", null) }
            }
            host.runOnUiThread {
                val intent = buildIntent(uri)
                    .putExtra("source_application", appId)
                    .putExtra("top_background_color", top)
                    .putExtra("bottom_background_color", bottom)
                host.grantUriPermission(INSTAGRAM_PACKAGE, uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                try {
                    host.startActivity(intent)
                    result.success(null)
                } catch (e: ActivityNotFoundException) {
                    result.error("INSTAGRAM_NOT_INSTALLED", "Instagram is not installed", null)
                } catch (e: RuntimeException) {
                    Log.w(TAG, "Instagram refused the story intent", e)
                    result.error("LAUNCH_FAILED", "Instagram could not be opened", null)
                }
            }
        }
    }

    private fun buildIntent(sticker: Uri?): Intent {
        val intent = Intent(ACTION_ADD_TO_STORY).setType(MIME_PNG).setPackage(INSTAGRAM_PACKAGE)
        if (sticker != null) {
            intent.putExtra("interactive_asset_uri", sticker)
            intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        return intent
    }

    private fun resolves(host: Activity, intent: Intent): Boolean =
        intent.resolveActivity(host.packageManager) != null

    private fun writeCard(host: Activity, png: ByteArray): File {
        val dir = File(host.cacheDir, CACHE_DIR)
        if (!dir.isDirectory && !dir.mkdirs()) throw IOException("cannot create $dir")
        val file = File(dir, "story-${System.currentTimeMillis()}.png")
        FileOutputStream(file).use { out ->
            out.write(png)
            out.fd.sync()
        }
        return file
    }

    private fun cleanUp(host: Activity) {
        val files = File(host.cacheDir, CACHE_DIR).listFiles() ?: return
        val now = System.currentTimeMillis()
        for (file in files) {
            if (now - file.lastModified() > STALE_AFTER_MS && !file.delete()) Log.w(TAG, "could not delete ${file.name}")
        }
    }

    private fun isPng(data: ByteArray): Boolean =
        data.size > 8 && (data[0].toInt() and 0xFF) == 0x89 &&
            data[1] == 'P'.code.toByte() && data[2] == 'N'.code.toByte() && data[3] == 'G'.code.toByte()

    private fun colourOr(value: String?, fallback: String): String =
        if (value != null && HEX_COLOUR.matches(value)) value else fallback
}
