package app.meetifyy

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.media.AudioAttributes
import android.media.MediaMetadataRetriever
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.media.PlaybackParams
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.LruCache
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt

/**
 * Native Android voice-note recorder (AAC-LC `.m4a` via [MediaRecorder]) and
 * hardware-accelerated voice playback ([MediaPlayer] supporting `audio/mp4` and
 * `audio/webm` Opus with variable `PlaybackParams` speed `1× / 1.5× / 2×`).
 *
 * Keeps recording/playback completely off the Dart UI isolate and reports
 * playback progress and completion back over `app.meetifyy/voice`.
 */
object VoiceChannel {
    const val NAME = "app.meetifyy/voice"
    private const val RECORD_AUDIO_REQUEST_CODE = 6001
    private const val MAX_DURATION_MS = 300_000
    private const val PROGRESS_INTERVAL_MS = 45L

    private var activity: Activity? = null
    private var channel: MethodChannel? = null
    private var pendingPermissionResult: MethodChannel.Result? = null

    private var recorder: MediaRecorder? = null
    private var recordingFile: File? = null
    private var recordingStartMs: Long = 0L
    private var segmentStartMs: Long = 0L
    private var accumulatedRecordedMs: Long = 0L
    private var isRecorderPaused: Boolean = false

    private var player: MediaPlayer? = null
    private var currentPlaybackId: String? = null
    private var playbackPrepared: Boolean = false
    private var playbackSpeed: Float = 1.0f
    private var pendingSeekMs: Int = 0

    private val handler = Handler(Looper.getMainLooper())
    private val videoMetaExecutor = Executors.newFixedThreadPool(2)
    private val videoMetaCache = object : LruCache<String, Map<String, Any?>>(120) {}

    private fun sha256Hex(value: String): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(value.toByteArray(Charsets.UTF_8))
        return buildString(digest.size * 2) {
            for (b in digest) {
                append(((b.toInt() and 0xff) + 0x100).toString(16).substring(1))
            }
        }
    }
    private val progressTicker = object : Runnable {
        override fun run() {
            val mp = player ?: return
            val id = currentPlaybackId ?: return
            if (!playbackPrepared) return
            val playing = try {
                mp.isPlaying
            } catch (_: IllegalStateException) {
                false
            }
            if (!playing) return
            val pos = try {
                mp.currentPosition
            } catch (_: IllegalStateException) {
                0
            }
            val dur = try {
                mp.duration
            } catch (_: IllegalStateException) {
                0
            }
            channel?.invokeMethod(
                "onProgress",
                mapOf(
                    "id" to id,
                    "positionMs" to pos,
                    "durationMs" to dur,
                ),
            )
            handler.postDelayed(this, PROGRESS_INTERVAL_MS)
        }
    }

    fun register(host: Activity, messenger: BinaryMessenger) {
        activity = host
        val ch = MethodChannel(messenger, NAME)
        channel = ch
        ch.setMethodCallHandler(::onMethodCall)
    }

    fun unregister() {
        handler.removeCallbacksAndMessages(null)
        stopAndReleaseRecorder(deleteFile = true)
        stopAndReleasePlayer(notify = false)
        channel?.setMethodCallHandler(null)
        channel = null
        pendingPermissionResult = null
        activity = null
    }

    fun onRequestPermissionsResult(
        requestCode: Int,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != RECORD_AUDIO_REQUEST_CODE) return false
        val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        pendingPermissionResult?.success(granted)
        pendingPermissionResult = null
        return true
    }

    private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "hasPermission" -> result.success(hasAudioPermission())
            "requestPermission" -> handleRequestPermission(result)
            "startRecording" -> handleStartRecording(result)
            "pauseRecording" -> handlePauseRecording(result)
            "resumeRecording" -> handleResumeRecording(result)
            "getAmplitude" -> result.success(readNormalizedAmplitude())
            "stopRecording" -> handleStopRecording(result)
            "cancelRecording" -> {
                stopAndReleaseRecorder(deleteFile = true)
                result.success(null)
            }
            "play" -> handlePlay(call, result)
            "pause" -> handlePause(result)
            "seekTo" -> handleSeekTo(call, result)
            "setSpeed" -> handleSetSpeed(call, result)
            "stopPlayback" -> {
                stopAndReleasePlayer(notify = false)
                result.success(null)
            }
            "extractVideoMetadata" -> handleExtractVideoMetadata(call, result)
            "clearVideoThumbCache" -> handleClearVideoThumbCache(result)
            else -> result.notImplemented()
        }
    }

    private fun hasAudioPermission(): Boolean {
        val act = activity ?: return false
        return ContextCompat.checkSelfPermission(act, Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun handleRequestPermission(result: MethodChannel.Result) {
        val act = activity
        if (act == null) {
            result.success(false)
            return
        }
        if (hasAudioPermission()) {
            result.success(true)
            return
        }
        if (pendingPermissionResult != null) {
            pendingPermissionResult?.success(false)
        }
        pendingPermissionResult = result
        ActivityCompat.requestPermissions(
            act,
            arrayOf(Manifest.permission.RECORD_AUDIO),
            RECORD_AUDIO_REQUEST_CODE,
        )
    }

    private fun handleStartRecording(result: MethodChannel.Result) {
        val act = activity
        if (act == null) {
            result.error("no_activity", "No active window", null)
            return
        }
        if (!hasAudioPermission()) {
            result.error("permission_denied", "Microphone access denied", null)
            return
        }
        stopAndReleaseRecorder(deleteFile = true)
        try {
            val dir = File(act.cacheDir, "voice_notes").apply { mkdirs() }
            val outFile = File(dir, "voice_${System.currentTimeMillis()}.m4a")
            val rec = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                MediaRecorder(act)
            } else {
                @Suppress("DEPRECATION")
                MediaRecorder()
            }
            rec.setAudioSource(MediaRecorder.AudioSource.MIC)
            rec.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            rec.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            rec.setAudioChannels(1)
            rec.setAudioSamplingRate(44_100)
            rec.setAudioEncodingBitRate(96_000)
            rec.setMaxDuration(MAX_DURATION_MS + 1_000)
            rec.setOutputFile(outFile.absolutePath)
            rec.setOnInfoListener { _, what, _ ->
                if (what == MediaRecorder.MEDIA_RECORDER_INFO_MAX_DURATION_REACHED) {
                    handler.post { channel?.invokeMethod("onRecordMaxDuration", null) }
                }
            }
            rec.prepare()
            rec.start()
            recorder = rec
            recordingFile = outFile
            val now = System.currentTimeMillis()
            recordingStartMs = now
            segmentStartMs = now
            accumulatedRecordedMs = 0L
            isRecorderPaused = false
            result.success(outFile.absolutePath)
        } catch (t: Throwable) {
            stopAndReleaseRecorder(deleteFile = true)
            result.error("record_start_failed", t.message ?: "Could not start recording", null)
        }
    }

    private fun handlePauseRecording(result: MethodChannel.Result) {
        val rec = recorder
        if (rec == null) {
            result.error("not_recording", "No active recording", null)
            return
        }
        if (isRecorderPaused) {
            result.success(accumulatedRecordedMs)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            try {
                rec.pause()
                accumulatedRecordedMs += (System.currentTimeMillis() - segmentStartMs).coerceAtLeast(0L)
                isRecorderPaused = true
                result.success(accumulatedRecordedMs)
            } catch (t: Throwable) {
                result.error("pause_failed", t.message ?: "Could not pause recording", null)
            }
        } else {
            result.error("unsupported", "Pause requires Android 7.0+", null)
        }
    }

    private fun handleResumeRecording(result: MethodChannel.Result) {
        val rec = recorder
        if (rec == null) {
            result.error("not_recording", "No active recording", null)
            return
        }
        if (!isRecorderPaused) {
            result.success(accumulatedRecordedMs)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            try {
                rec.resume()
                segmentStartMs = System.currentTimeMillis()
                isRecorderPaused = false
                result.success(accumulatedRecordedMs)
            } catch (t: Throwable) {
                result.error("resume_failed", t.message ?: "Could not resume recording", null)
            }
        } else {
            result.error("unsupported", "Resume requires Android 7.0+", null)
        }
    }

    private fun readNormalizedAmplitude(): Double {
        if (isRecorderPaused) return 0.0
        val rec = recorder ?: return 0.0
        return try {
            val raw = rec.maxAmplitude.coerceAtLeast(0)
            val norm = raw.toDouble() / 32767.0
            min(1.0, norm.pow(0.7) * 2.2)
        } catch (_: Throwable) {
            0.0
        }
    }

    private fun handleStopRecording(result: MethodChannel.Result) {
        val rec = recorder
        val file = recordingFile
        val elapsedMs = accumulatedRecordedMs + if (isRecorderPaused) {
            0L
        } else {
            (System.currentTimeMillis() - segmentStartMs).coerceAtLeast(0L)
        }
        recorder = null
        recordingFile = null
        accumulatedRecordedMs = 0L
        segmentStartMs = 0L
        isRecorderPaused = false
        if (rec == null || file == null) {
            result.success(null)
            return
        }
        try {
            rec.stop()
        } catch (_: RuntimeException) {
            // Short tap (< 1 frame) can throw on MediaRecorder.stop().
        }
        try {
            rec.reset()
            rec.release()
        } catch (_: Throwable) {
        }
        if (!file.exists() || file.length() <= 0L) {
            file.delete()
            result.success(null)
            return
        }
        result.success(
            mapOf(
                "path" to file.absolutePath,
                "durationMs" to elapsedMs,
                "sizeBytes" to file.length(),
                "mimeType" to "audio/mp4",
            ),
        )
    }

    private fun stopAndReleaseRecorder(deleteFile: Boolean) {
        val rec = recorder
        val file = recordingFile
        recorder = null
        recordingFile = null
        accumulatedRecordedMs = 0L
        segmentStartMs = 0L
        isRecorderPaused = false
        if (rec != null) {
            try {
                rec.stop()
            } catch (_: Throwable) {
            }
            try {
                rec.reset()
                rec.release()
            } catch (_: Throwable) {
            }
        }
        if (deleteFile) {
            file?.delete()
        }
    }

    private fun handlePlay(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id")
        val url = call.argument<String>("url")
        val speed = (call.argument<Double>("speed") ?: 1.0).toFloat()
        val positionMs = (call.argument<Number>("positionMs")?.toInt() ?: 0).coerceAtLeast(0)
        if (id.isNullOrEmpty() || url.isNullOrEmpty()) {
            result.error("bad_args", "play requires id and url", null)
            return
        }

        // Resume existing prepared player when same id is paused.
        val existing = player
        if (existing != null && currentPlaybackId == id && playbackPrepared) {
            try {
                playbackSpeed = speed
                applySpeed(existing, speed)
                if (positionMs > 0 && kotlin.math.abs(existing.currentPosition - positionMs) > 150) {
                    existing.seekTo(positionMs)
                }
                existing.start()
                handler.removeCallbacks(progressTicker)
                handler.post(progressTicker)
                result.success(null)
                return
            } catch (_: Throwable) {
                stopAndReleasePlayer(notify = false)
            }
        }

        stopAndReleasePlayer(notify = false)
        currentPlaybackId = id
        playbackSpeed = speed
        pendingSeekMs = positionMs
        playbackPrepared = false

        try {
            val mp = MediaPlayer().apply {
                setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build(),
                )
                setDataSource(url)
                setOnPreparedListener { ready ->
                    if (player !== ready || currentPlaybackId != id) return@setOnPreparedListener
                    playbackPrepared = true
                    if (pendingSeekMs > 0) {
                        try {
                            ready.seekTo(pendingSeekMs)
                        } catch (_: Throwable) {
                        }
                    }
                    applySpeed(ready, playbackSpeed)
                    ready.start()
                    val dur = try {
                        ready.duration
                    } catch (_: Throwable) {
                        0
                    }
                    channel?.invokeMethod(
                        "onPrepared",
                        mapOf("id" to id, "durationMs" to dur),
                    )
                    handler.removeCallbacks(progressTicker)
                    handler.post(progressTicker)
                }
                setOnCompletionListener {
                    if (currentPlaybackId != id) return@setOnCompletionListener
                    handler.removeCallbacks(progressTicker)
                    channel?.invokeMethod("onComplete", mapOf("id" to id))
                }
                setOnErrorListener { _, what, extra ->
                    if (currentPlaybackId != id) return@setOnErrorListener true
                    stopAndReleasePlayer(notify = false)
                    channel?.invokeMethod(
                        "onError",
                        mapOf("id" to id, "what" to what, "extra" to extra),
                    )
                    true
                }
                prepareAsync()
            }
            player = mp
            result.success(null)
        } catch (t: Throwable) {
            stopAndReleasePlayer(notify = false)
            result.error("play_failed", t.message ?: "Could not play audio", null)
        }
    }

    private fun applySpeed(mp: MediaPlayer, speed: Float) {
        try {
            mp.playbackParams = PlaybackParams().setSpeed(speed.coerceIn(0.5f, 2.5f))
        } catch (_: Throwable) {
            // Some codecs/emulators do not support variable speed.
        }
    }

    private fun handlePause(result: MethodChannel.Result) {
        handler.removeCallbacks(progressTicker)
        val mp = player
        if (mp != null && playbackPrepared) {
            try {
                if (mp.isPlaying) mp.pause()
            } catch (_: Throwable) {
            }
        }
        result.success(null)
    }

    private fun handleSeekTo(call: MethodCall, result: MethodChannel.Result) {
        val positionMs = (call.argument<Number>("positionMs")?.toInt() ?: 0).coerceAtLeast(0)
        pendingSeekMs = positionMs
        val mp = player
        if (mp != null && playbackPrepared) {
            try {
                mp.seekTo(positionMs)
            } catch (_: Throwable) {
            }
        }
        result.success(null)
    }

    private fun handleSetSpeed(call: MethodCall, result: MethodChannel.Result) {
        val speed = (call.argument<Double>("speed") ?: 1.0).toFloat()
        playbackSpeed = speed
        val mp = player
        if (mp != null && playbackPrepared) {
            finalCheckAndApplySpeed(mp, speed)
        }
        result.success(null)
    }

    private fun finalCheckAndApplySpeed(mp: MediaPlayer, speed: Float) {
        val wasPlaying = try {
            mp.isPlaying
        } catch (_: Throwable) {
            false
        }
        applySpeed(mp, speed)
        if (!wasPlaying) {
            try {
                if (mp.isPlaying) mp.pause()
            } catch (_: Throwable) {
            }
        }
    }

    private fun stopAndReleasePlayer(notify: Boolean) {
        val prevId = currentPlaybackId
        handler.removeCallbacks(progressTicker)
        playbackPrepared = false
        currentPlaybackId = null
        val mp = player
        player = null
        if (mp != null) {
            try {
                mp.stop()
            } catch (_: Throwable) {
            }
            try {
                mp.reset()
                mp.release()
            } catch (_: Throwable) {
            }
        }
        if (notify && prevId != null) {
            channel?.invokeMethod("onComplete", mapOf("id" to prevId))
        }
    }

    private fun handleClearVideoThumbCache(result: MethodChannel.Result) {
        synchronized(videoMetaCache) {
            videoMetaCache.evictAll()
        }
        val act = activity
        if (act != null) {
            videoMetaExecutor.execute {
                try {
                    File(act.cacheDir, "video_thumbs").deleteRecursively()
                } catch (_: Throwable) {
                }
            }
        }
        result.success(null)
    }

    private fun handleExtractVideoMetadata(call: MethodCall, result: MethodChannel.Result) {
        val rawSource = call.argument<String>("source")?.trim()
        val cacheKeyArg = call.argument<String>("cacheKey")?.trim()
        val headers = call.argument<Map<String, String>>("headers")
        val act = activity
        if (act == null || rawSource.isNullOrEmpty()) {
            result.success(null)
            return
        }

        val cacheId = if (!cacheKeyArg.isNullOrEmpty()) cacheKeyArg else rawSource
        val cacheDir = File(act.cacheDir, "video_thumbs").apply { mkdirs() }
        val thumbFile = File(cacheDir, "thumb_${sha256Hex(cacheId)}.jpg")
        val cached = synchronized(videoMetaCache) { videoMetaCache.get(cacheId) }
        if (cached != null && thumbFile.exists() && thumbFile.length() > 0L) {
            result.success(cached)
            return
        }

        videoMetaExecutor.execute {
            val retriever = MediaMetadataRetriever()
            try {
                if (rawSource.startsWith("http://") || rawSource.startsWith("https://")) {
                    retriever.setDataSource(rawSource, headers ?: emptyMap())
                } else {
                    val cleanPath = if (rawSource.startsWith("file://")) {
                        rawSource.removePrefix("file://")
                    } else {
                        rawSource
                    }
                    retriever.setDataSource(cleanPath)
                }

                var width = retriever
                    .extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)
                    ?.toIntOrNull() ?: 0
                var height = retriever
                    .extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)
                    ?.toIntOrNull() ?: 0
                val rotation = retriever
                    .extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)
                    ?.toIntOrNull() ?: 0
                if (rotation == 90 || rotation == 270) {
                    val tmp = width
                    width = height
                    height = tmp
                }
                val durationMs = retriever
                    .extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                    ?.toLongOrNull() ?: 0L

                if (!thumbFile.exists() || thumbFile.length() <= 0L) {
                    val rawBmp = retriever.getFrameAtTime(
                        100_000L,
                        MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                    ) ?: retriever.frameAtTime
                    if (rawBmp != null) {
                        if (width <= 0 || height <= 0) {
                            width = rawBmp.width
                            height = rawBmp.height
                        }
                        val maxDim = max(rawBmp.width, rawBmp.height)
                        val scaledBmp = if (maxDim > 720) {
                            val scale = 720f / maxDim.toFloat()
                            val targetW = max(1, (rawBmp.width * scale).roundToInt())
                            val targetH = max(1, (rawBmp.height * scale).roundToInt())
                            Bitmap.createScaledBitmap(rawBmp, targetW, targetH, true)
                        } else {
                            rawBmp
                        }
                        FileOutputStream(thumbFile).use { out ->
                            scaledBmp.compress(Bitmap.CompressFormat.JPEG, 82, out)
                        }
                        if (scaledBmp !== rawBmp) {
                            scaledBmp.recycle()
                        }
                        rawBmp.recycle()
                    }
                }

                val payload = mapOf<String, Any?>(
                    "width" to width,
                    "height" to height,
                    "durationMs" to durationMs,
                    "thumbnailPath" to if (thumbFile.exists() && thumbFile.length() > 0L) {
                        thumbFile.absolutePath
                    } else {
                        null
                    },
                )
                synchronized(videoMetaCache) {
                    videoMetaCache.put(cacheId, payload)
                }
                handler.post { result.success(payload) }
            } catch (_: Throwable) {
                handler.post { result.success(null) }
            } finally {
                try {
                    retriever.release()
                } catch (_: Throwable) {
                }
            }
        }
    }
}
