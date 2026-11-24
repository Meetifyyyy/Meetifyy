package app.meetifyy

import android.graphics.Bitmap
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Encodes upload images as WebP (`app.meetifyy/image_encode`, D-098).
 *
 * Flutter's engine can only encode PNG, which made every uploaded photo about
 * ten times the size of the website's WebP. Dart still decodes, orients and
 * resizes (one code path for every source format); this only turns the
 * finished pixels into WebP, on a background thread so the UI never waits.
 *
 * Input is Flutter's `rawRgba`: premultiplied RGBA, the same byte layout as an
 * ARGB_8888 bitmap, so the pixels are copied without conversion. A fully
 * opaque image is marked so, which keeps the alpha plane out of the file.
 */
object ImageEncodeChannel {
    const val NAME = "app.meetifyy/image_encode"

    private var channel: MethodChannel? = null
    private val main = Handler(Looper.getMainLooper())
    private val worker: ExecutorService = Executors.newSingleThreadExecutor { r ->
        Thread(r, "meetifyy-image-encode").apply { priority = Thread.NORM_PRIORITY - 1 }
    }

    fun register(messenger: BinaryMessenger) {
        val ch = MethodChannel(messenger, NAME)
        channel = ch
        ch.setMethodCallHandler(::onMethodCall)
    }

    fun unregister() {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "encodeWebp" -> {
                val rgba = call.argument<ByteArray>("rgba")
                val width = call.argument<Int>("width") ?: 0
                val height = call.argument<Int>("height") ?: 0
                val quality = (call.argument<Int>("quality") ?: 80).coerceIn(1, 100)
                if (rgba == null || width <= 0 || height <= 0 || rgba.size != width * height * 4) {
                    result.error("BAD_INPUT", "Expected width * height * 4 RGBA bytes.", null)
                    return
                }
                worker.execute {
                    val out = try {
                        encode(rgba, width, height, quality)
                    } catch (_: Throwable) {
                        null
                    }
                    main.post {
                        if (out != null) result.success(out) else result.error("ENCODE_FAILED", "WebP encoding failed.", null)
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun encode(rgba: ByteArray, width: Int, height: Int, quality: Int): ByteArray? {
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        try {
            bitmap.copyPixelsFromBuffer(ByteBuffer.wrap(rgba))
            bitmap.setHasAlpha(!isOpaque(rgba))
            val stream = ByteArrayOutputStream(rgba.size / 12)
            @Suppress("DEPRECATION")
            val format = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                Bitmap.CompressFormat.WEBP_LOSSY
            } else {
                Bitmap.CompressFormat.WEBP
            }
            if (!bitmap.compress(format, quality, stream)) return null
            return stream.toByteArray()
        } finally {
            bitmap.recycle()
        }
    }

    private fun isOpaque(rgba: ByteArray): Boolean {
        var i = 3
        while (i < rgba.size) {
            if (rgba[i] != 0xFF.toByte()) return false
            i += 4
        }
        return true
    }
}
