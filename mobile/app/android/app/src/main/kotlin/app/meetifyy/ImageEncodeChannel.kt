package app.meetifyy

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ColorSpace
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.media.ExifInterface
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Image work for uploads, done on the CPU (`app.meetifyy/image_encode`).
 *
 * - `prepareUpload` decodes, orients (EXIF), resizes and encodes a picked
 *   photo as WebP, with its thumbnail; `crop` cuts a region out of one.
 *   Neither touches the GPU. Reading a picture back from the GPU is not
 *   reliable on every phone: on a Galaxy Tab A9 (Mali-G57) Flutter's Impeller,
 *   under Vulkan and OpenGL ES alike, returned stale or another picture's
 *   pixels for a few percent of reads, so an upload could have carried the
 *   wrong photo. Android's own decoder and encoder have no such step.
 * - `encodeWebp` / `encodePng` encode pixels Dart has already checked
 *   (core/media/gpu_readback.dart). Flutter's engine encodes PNG only by
 *   reading the GPU again, and WebP not at all (D-098).
 *
 * All of it runs on one background thread, so the UI never waits.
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
            "encodePng" -> {
                val rgba = call.argument<ByteArray>("rgba")
                val width = call.argument<Int>("width") ?: 0
                val height = call.argument<Int>("height") ?: 0
                if (rgba == null || width <= 0 || height <= 0 || rgba.size != width * height * 4) {
                    result.error("BAD_INPUT", "Expected width * height * 4 RGBA bytes.", null)
                    return
                }
                runOff(result, "ENCODE_FAILED") { encodePng(rgba, width, height) }
            }
            "prepareUpload" -> {
                val bytes = call.argument<ByteArray>("bytes")
                val maxEdge = call.argument<Int>("maxEdge") ?: 0
                val thumbEdge = call.argument<Int>("thumbEdge") ?: 0
                val quality = (call.argument<Int>("quality") ?: 80).coerceIn(1, 100)
                val thumbQuality = (call.argument<Int>("thumbQuality") ?: 70).coerceIn(1, 100)
                val softMaxBytes = call.argument<Int>("softMaxBytes") ?: 0
                if (bytes == null || bytes.isEmpty() || maxEdge <= 0) {
                    result.error("BAD_INPUT", "Expected image bytes and a positive maxEdge.", null)
                    return
                }
                runOff(result, "DECODE_FAILED") {
                    prepareUpload(bytes, maxEdge, thumbEdge, quality, thumbQuality, softMaxBytes)
                }
            }
            "crop" -> {
                val bytes = call.argument<ByteArray>("bytes")
                val left = call.argument<Double>("left") ?: -1.0
                val top = call.argument<Double>("top") ?: -1.0
                val right = call.argument<Double>("right") ?: -1.0
                val bottom = call.argument<Double>("bottom") ?: -1.0
                val maxEdge = call.argument<Int>("maxEdge") ?: 0
                if (bytes == null || bytes.isEmpty() || maxEdge <= 0 ||
                    left < 0.0 || top < 0.0 || right > 1.0 || bottom > 1.0 || left >= right || top >= bottom
                ) {
                    result.error("BAD_INPUT", "Expected image bytes, a crop inside 0..1 and a positive maxEdge.", null)
                    return
                }
                runOff(result, "DECODE_FAILED") { crop(bytes, left, top, right, bottom, maxEdge) }
            }
            else -> result.notImplemented()
        }
    }

    /** Runs [work] on the worker; null or a throw answers [code]. */
    private fun runOff(result: MethodChannel.Result, code: String, work: () -> Any?) {
        worker.execute {
            val out = try {
                work()
            } catch (_: Throwable) {
                // OutOfMemoryError included: the upload fails with a message
                // instead of taking the app down.
                null
            }
            main.post {
                if (out != null) result.success(out) else result.error(code, "Image processing failed.", null)
            }
        }
    }

    private fun encodePng(rgba: ByteArray, width: Int, height: Int): ByteArray? {
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        try {
            bitmap.copyPixelsFromBuffer(ByteBuffer.wrap(rgba))
            bitmap.setHasAlpha(!isOpaque(rgba))
            val stream = ByteArrayOutputStream(rgba.size / 4)
            if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, stream)) return null
            return stream.toByteArray()
        } finally {
            bitmap.recycle()
        }
    }

    private fun prepareUpload(
        bytes: ByteArray,
        maxEdge: Int,
        thumbEdge: Int,
        quality: Int,
        thumbQuality: Int,
        softMaxBytes: Int,
    ): Map<String, Any>? {
        val source = decodeOriented(bytes, maxEdge) ?: return null
        try {
            val primary = scaleTo(source, maxEdge)
            try {
                var q = quality
                var encoded = encodeBitmap(primary, q, webp = true) ?: return null
                while (softMaxBytes > 0 && encoded.size > softMaxBytes && q > 60) {
                    q -= 10
                    encoded = encodeBitmap(primary, q, webp = true) ?: encoded
                }
                val out = hashMapOf<String, Any>(
                    "bytes" to encoded,
                    "width" to primary.width,
                    "height" to primary.height,
                )
                if (thumbEdge > 0 && thumbEdge < maxOf(primary.width, primary.height)) {
                    val thumb = scaleTo(source, thumbEdge)
                    try {
                        // The thumbnail is best-effort, as in Dart.
                        encodeBitmap(thumb, thumbQuality, webp = true)?.let {
                            out["thumb"] = hashMapOf<String, Any>(
                                "bytes" to it,
                                "width" to thumb.width,
                                "height" to thumb.height,
                            )
                        }
                    } finally {
                        if (thumb !== source) thumb.recycle()
                    }
                }
                return out
            } finally {
                if (primary !== source) primary.recycle()
            }
        } finally {
            source.recycle()
        }
    }

    /** The region [left]..[bottom] (fractions of the oriented picture), at most [maxEdge], as PNG. */
    private fun crop(bytes: ByteArray, left: Double, top: Double, right: Double, bottom: Double, maxEdge: Int): Map<String, Any>? {
        // Decode just large enough that the region still has maxEdge pixels.
        val smaller = minOf(right - left, bottom - top).coerceAtLeast(0.01)
        val decodeEdge = kotlin.math.ceil(maxEdge / smaller).toInt()
        val source = decodeOriented(bytes, decodeEdge) ?: return null
        try {
            val x = (left * source.width).toInt().coerceIn(0, source.width - 1)
            val y = (top * source.height).toInt().coerceIn(0, source.height - 1)
            val w = ((right * source.width).toInt() - x).coerceIn(1, source.width - x)
            val h = ((bottom * source.height).toInt() - y).coerceIn(1, source.height - y)
            val region = Bitmap.createBitmap(source, x, y, w, h)
            try {
                val out = scaleTo(region, maxEdge)
                try {
                    val png = encodeBitmap(out, 100, webp = false) ?: return null
                    return hashMapOf("bytes" to png, "width" to out.width, "height" to out.height)
                } finally {
                    if (out !== region) out.recycle()
                }
            } finally {
                if (region !== source) region.recycle()
            }
        } finally {
            source.recycle()
        }
    }

    /**
     * [bytes] decoded in CPU memory, turned upright (EXIF), as sRGB, sampled
     * down by powers of two while the longer edge stays at least [minLongEdge]
     * (a 12 MP photo never needs 48 MB of pixels for a 2048 px upload).
     */
    private fun decodeOriented(bytes: ByteArray, minLongEdge: Int): Bitmap? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val source = ImageDecoder.createSource(ByteBuffer.wrap(bytes))
            return ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                decoder.setTargetColorSpace(ColorSpace.get(ColorSpace.Named.SRGB))
                val sample = sampleFor(maxOf(info.size.width, info.size.height), minLongEdge)
                if (sample > 1) decoder.setTargetSampleSize(sample)
            }
        }
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        val options = BitmapFactory.Options().apply {
            inSampleSize = sampleFor(maxOf(bounds.outWidth, bounds.outHeight), minLongEdge)
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options) ?: return null
        val orientation = try {
            ExifInterface(ByteArrayInputStream(bytes))
                .getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
        } catch (_: Exception) {
            ExifInterface.ORIENTATION_NORMAL
        }
        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.setScale(-1f, 1f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.setRotate(180f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.setScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> { matrix.setRotate(90f); matrix.postScale(-1f, 1f) }
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.setRotate(90f)
            ExifInterface.ORIENTATION_TRANSVERSE -> { matrix.setRotate(-90f); matrix.postScale(-1f, 1f) }
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.setRotate(-90f)
            else -> return decoded
        }
        val upright = Bitmap.createBitmap(decoded, 0, 0, decoded.width, decoded.height, matrix, true)
        if (upright !== decoded) decoded.recycle()
        return upright
    }

    private fun sampleFor(longEdge: Int, minLongEdge: Int): Int {
        if (minLongEdge <= 0) return 1
        var sample = 1
        while (longEdge / (sample * 2) >= minLongEdge) sample *= 2
        return sample
    }

    /**
     * [source] with neither edge over [maxEdge] (never enlarged; [source]
     * itself when it already fits). Halves first, so a big reduction is
     * averaged rather than skipped over, then one filtered step to size.
     */
    private fun scaleTo(source: Bitmap, maxEdge: Int): Bitmap {
        val longer = maxOf(source.width, source.height)
        if (longer <= maxEdge) return source
        val scale = maxEdge.toDouble() / longer
        val targetW = maxOf(1, Math.round(source.width * scale).toInt())
        val targetH = maxOf(1, Math.round(source.height * scale).toInt())
        var current = source
        while (current.width / 2 >= targetW * 2 && current.height / 2 >= targetH * 2) {
            val half = Bitmap.createScaledBitmap(current, current.width / 2, current.height / 2, true)
            if (current !== source) current.recycle()
            current = half
        }
        val out = Bitmap.createScaledBitmap(current, targetW, targetH, true)
        if (current !== source && current !== out) current.recycle()
        return out
    }

    private fun encodeBitmap(bitmap: Bitmap, quality: Int, webp: Boolean): ByteArray? {
        @Suppress("DEPRECATION")
        val format = when {
            !webp -> Bitmap.CompressFormat.PNG
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.R -> Bitmap.CompressFormat.WEBP_LOSSY
            else -> Bitmap.CompressFormat.WEBP
        }
        val stream = ByteArrayOutputStream(bitmap.byteCount / 12)
        if (!bitmap.compress(format, quality, stream)) return null
        val out = stream.toByteArray()
        return if (out.isEmpty()) null else out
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
