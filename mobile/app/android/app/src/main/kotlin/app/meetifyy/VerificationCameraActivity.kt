package app.meetifyy

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ImageFormat
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.SurfaceTexture
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.hardware.camera2.CameraAccessException
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.media.ImageReader
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.util.Size
import android.util.TypedValue
import android.view.Gravity
import android.view.Surface
import android.view.TextureView
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import java.io.File
import java.io.FileOutputStream
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/**
 * Full-screen native Android Camera2 live verification capture activity.
 *
 * Replaces Capacitor's WebView `getUserMedia` + canvas workaround with a direct
 * Camera2 pipeline: instant autofocus/exposure, front-camera mirror preview and
 * mirrored JPEG output for `selfie`, rear camera for `id`, face/ID frame guide,
 * camera switching when both lenses exist, and in-activity frame review
 * (Retake / Use this photo) before returning an EXIF-stripped JPEG path.
 */
class VerificationCameraActivity : Activity() {

    private var mode: String = MODE_SELFIE
    private var facing: Int = CameraCharacteristics.LENS_FACING_FRONT
    private var hasFrontCamera = false
    private var hasBackCamera = false
    private var sensorOrientation = 0

    private lateinit var rootLayout: FrameLayout
    private lateinit var textureView: TextureView
    private lateinit var guideOverlay: FrameGuideOverlay
    private lateinit var previewImage: ImageView
    private lateinit var topBar: FrameLayout
    private lateinit var switchButton: CircleIconButton
    private lateinit var closeButton: CircleIconButton
    private lateinit var bottomLiveBar: LinearLayout
    private lateinit var shutterOuter: FrameLayout
    private lateinit var bottomReviewBar: LinearLayout
    private lateinit var statusLabel: TextView

    private var cameraThread: HandlerThread? = null
    private var cameraHandler: Handler? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    private var cameraDevice: CameraDevice? = null
    private var captureSession: CameraCaptureSession? = null
    private var imageReader: ImageReader? = null
    private var previewSize: Size = Size(1280, 720)
    private var captureSize: Size = Size(1920, 1080)

    private var isCapturing = false
    private var capturedFile: File? = null
    private var capturedBitmap: Bitmap? = null

    private val surfaceListener = object : TextureView.SurfaceTextureListener {
        override fun onSurfaceTextureAvailable(surface: SurfaceTexture, width: Int, height: Int) {
            configureTransform(width, height)
            openCamera()
        }

        override fun onSurfaceTextureSizeChanged(surface: SurfaceTexture, width: Int, height: Int) {
            configureTransform(width, height)
        }

        override fun onSurfaceTextureDestroyed(surface: SurfaceTexture): Boolean = true

        override fun onSurfaceTextureUpdated(surface: SurfaceTexture) = Unit
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        mode = intent.getStringExtra(EXTRA_MODE) ?: MODE_SELFIE
        facing = if (mode == MODE_ID) {
            CameraCharacteristics.LENS_FACING_BACK
        } else {
            CameraCharacteristics.LENS_FACING_FRONT
        }

        detectAvailableCameras()
        if (!hasFrontCamera && !hasBackCamera) {
            finishWithError(ERR_NO_CAMERA, "No camera was found on this device.")
            return
        }
        if (facing == CameraCharacteristics.LENS_FACING_FRONT && !hasFrontCamera) {
            facing = CameraCharacteristics.LENS_FACING_BACK
        } else if (facing == CameraCharacteristics.LENS_FACING_BACK && !hasBackCamera) {
            facing = CameraCharacteristics.LENS_FACING_FRONT
        }

        buildUi()
        setContentView(rootLayout)
    }

    override fun onResume() {
        super.onResume()
        startCameraThread()
        if (capturedFile == null) {
            if (textureView.isAvailable) {
                configureTransform(textureView.width, textureView.height)
                openCamera()
            } else {
                textureView.surfaceTextureListener = surfaceListener
            }
        }
    }

    override fun onPause() {
        closeCamera()
        stopCameraThread()
        super.onPause()
    }

    override fun onDestroy() {
        capturedBitmap?.recycle()
        capturedBitmap = null
        super.onDestroy()
    }

    private fun dp(value: Float): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value, resources.displayMetrics).toInt()

    private fun detectAvailableCameras() {
        val manager = getSystemService(Context.CAMERA_SERVICE) as? CameraManager ?: return
        try {
            for (id in manager.cameraIdList) {
                val chars = manager.getCameraCharacteristics(id)
                when (chars.get(CameraCharacteristics.LENS_FACING)) {
                    CameraCharacteristics.LENS_FACING_FRONT -> hasFrontCamera = true
                    CameraCharacteristics.LENS_FACING_BACK -> hasBackCamera = true
                }
            }
        } catch (_: Exception) {
            // Handled by empty camera check.
        }
    }

    private fun buildUi() {
        rootLayout = FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
        }

        textureView = TextureView(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            )
        }
        rootLayout.addView(textureView)

        guideOverlay = FrameGuideOverlay(this, isSelfie = mode != MODE_ID).apply {
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            )
        }
        rootLayout.addView(guideOverlay)

        previewImage = ImageView(this).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            setBackgroundColor(Color.BLACK)
            visibility = View.GONE
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            )
        }
        rootLayout.addView(previewImage)

        statusLabel = TextView(this).apply {
            text = "Starting camera..."
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            gravity = Gravity.CENTER
            setBackgroundColor(Color.argb(215, 0, 0, 0))
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            )
        }
        rootLayout.addView(statusLabel)

        // Top controls (switch camera left, close right)
        topBar = FrameLayout(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.TOP,
            )
            setPadding(dp(16f), dp(20f), dp(16f), dp(12f))
        }

        switchButton = CircleIconButton(this, CircleIconButton.IconKind.SWITCH, darkBg = true).apply {
            contentDescription = "Switch front and rear camera"
            visibility = if (hasFrontCamera && hasBackCamera) View.VISIBLE else View.GONE
            layoutParams = FrameLayout.LayoutParams(dp(42f), dp(42f), Gravity.START or Gravity.CENTER_VERTICAL)
            setOnClickListener { switchCamera() }
        }
        topBar.addView(switchButton)

        closeButton = CircleIconButton(this, CircleIconButton.IconKind.CLOSE, darkBg = true).apply {
            contentDescription = "Close camera"
            layoutParams = FrameLayout.LayoutParams(dp(42f), dp(42f), Gravity.END or Gravity.CENTER_VERTICAL)
            setOnClickListener {
                cleanupCapturedTemp()
                setResult(RESULT_CANCELED)
                finish()
            }
        }
        topBar.addView(closeButton)
        rootLayout.addView(topBar)

        // Bottom live controls (hint + shutter button)
        bottomLiveBar = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM,
            )
            setPadding(dp(24f), dp(12f), dp(24f), dp(32f))
        }

        val hintText = TextView(this).apply {
            text = if (mode == MODE_ID) {
                "Fit the whole ID inside the frame, flat and in good light."
            } else {
                "Face the camera in good light, without sunglasses or a mask."
            }
            setTextColor(Color.argb(235, 255, 255, 255))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
            typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
            gravity = Gravity.CENTER
            setPadding(dp(12f), dp(6f), dp(12f), dp(18f))
        }
        bottomLiveBar.addView(hintText)

        shutterOuter = FrameLayout(this).apply {
            contentDescription = "Take photo"
            layoutParams = LinearLayout.LayoutParams(dp(68f), dp(68f))
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.TRANSPARENT)
                setStroke(dp(3f), Color.WHITE)
            }
            val inner = View(this@VerificationCameraActivity).apply {
                layoutParams = FrameLayout.LayoutParams(dp(54f), dp(54f), Gravity.CENTER)
                background = GradientDrawable().apply {
                    shape = GradientDrawable.OVAL
                    setColor(Color.WHITE)
                }
            }
            addView(inner)
            setOnClickListener { capturePhoto() }
        }
        bottomLiveBar.addView(shutterOuter)
        rootLayout.addView(bottomLiveBar)

        // Bottom review controls (Retake + Confirm inside frosted pill)
        bottomReviewBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            visibility = View.GONE
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.WRAP_CONTENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL,
            ).apply {
                bottomMargin = dp(32f)
            }
            setPadding(dp(14f), dp(10f), dp(14f), dp(10f))
            background = GradientDrawable().apply {
                cornerRadius = dp(999f).toFloat()
                setColor(Color.argb(185, 0, 0, 0))
                setStroke(dp(1f), Color.argb(55, 255, 255, 255))
            }
        }

        val retakeBtn = CircleIconButton(this, CircleIconButton.IconKind.SWITCH, darkBg = true).apply {
            contentDescription = "Retake photo"
            layoutParams = LinearLayout.LayoutParams(dp(48f), dp(48f)).apply {
                marginEnd = dp(18f)
            }
            setOnClickListener { retakePhoto() }
        }
        bottomReviewBar.addView(retakeBtn)

        val confirmBtn = CircleIconButton(this, CircleIconButton.IconKind.CHECK, darkBg = false).apply {
            contentDescription = "Use this photo"
            layoutParams = LinearLayout.LayoutParams(dp(52f), dp(52f))
            setOnClickListener { confirmPhoto() }
        }
        bottomReviewBar.addView(confirmBtn)
        rootLayout.addView(bottomReviewBar)

        rootLayout.setOnApplyWindowInsetsListener { _, insets ->
            val topInset: Int
            val bottomInset: Int
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val sys = insets.getInsets(WindowInsets.Type.systemBars())
                topInset = sys.top
                bottomInset = sys.bottom
            } else {
                @Suppress("DEPRECATION")
                topInset = insets.systemWindowInsetTop
                @Suppress("DEPRECATION")
                bottomInset = insets.systemWindowInsetBottom
            }
            topBar.setPadding(dp(16f), topInset + dp(12f), dp(16f), dp(12f))
            bottomLiveBar.setPadding(dp(24f), dp(12f), dp(24f), bottomInset + dp(24f))
            (bottomReviewBar.layoutParams as FrameLayout.LayoutParams).bottomMargin = bottomInset + dp(28f)
            insets
        }
    }

    private fun startCameraThread() {
        if (cameraThread != null) return
        val thread = HandlerThread("MeetifyyVerificationCamera").also { it.start() }
        cameraThread = thread
        cameraHandler = Handler(thread.looper)
    }

    private fun stopCameraThread() {
        cameraThread?.quitSafely()
        try {
            cameraThread?.join(500)
        } catch (_: InterruptedException) {
            // Ignore
        }
        cameraThread = null
        cameraHandler = null
    }

    private fun findCameraIdForFacing(manager: CameraManager, targetFacing: Int): String? {
        for (id in manager.cameraIdList) {
            val chars = manager.getCameraCharacteristics(id)
            if (chars.get(CameraCharacteristics.LENS_FACING) == targetFacing) {
                return id
            }
        }
        return manager.cameraIdList.firstOrNull()
    }

    @SuppressLint("MissingPermission")
    private fun openCamera() {
        val manager = getSystemService(Context.CAMERA_SERVICE) as? CameraManager
        if (manager == null) {
            finishWithError(ERR_UNAVAILABLE, "Camera service unavailable.")
            return
        }
        val handler = cameraHandler ?: return

        try {
            val cameraId = findCameraIdForFacing(manager, facing)
            if (cameraId == null) {
                finishWithError(ERR_NO_CAMERA, "No camera was found on this device.")
                return
            }
            val chars = manager.getCameraCharacteristics(cameraId)
            sensorOrientation = chars.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 0
            val map = chars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
            if (map != null) {
                val targetW = if (mode == MODE_ID) 1920 else 1280
                val targetH = if (mode == MODE_ID) 1080 else 720
                val previewSizes = map.getOutputSizes(SurfaceTexture::class.java)
                if (previewSizes != null && previewSizes.isNotEmpty()) {
                    previewSize = chooseOptimalSize(previewSizes, targetW, targetH)
                }
                val jpegSizes = map.getOutputSizes(ImageFormat.JPEG)
                if (jpegSizes != null && jpegSizes.isNotEmpty()) {
                    captureSize = chooseOptimalSize(jpegSizes, targetW, targetH)
                }
            }

            mainHandler.post {
                if (textureView.isAvailable) {
                    configureTransform(textureView.width, textureView.height)
                }
            }

            manager.openCamera(cameraId, object : CameraDevice.StateCallback() {
                override fun onOpened(camera: CameraDevice) {
                    cameraDevice = camera
                    createPreviewSession(camera)
                }

                override fun onDisconnected(camera: CameraDevice) {
                    camera.close()
                    cameraDevice = null
                }

                override fun onError(camera: CameraDevice, error: Int) {
                    camera.close()
                    cameraDevice = null
                    mainHandler.post {
                        finishWithError(
                            ERR_IN_USE,
                            "The camera could not start. It may already be in use by another application.",
                        )
                    }
                }
            }, handler)
        } catch (e: SecurityException) {
            finishWithError(ERR_PERMISSION_DENIED, e.message ?: "Camera permission denied.")
        } catch (e: CameraAccessException) {
            finishWithError(ERR_IN_USE, e.message ?: "The camera could not start.")
        } catch (e: Exception) {
            finishWithError(ERR_UNAVAILABLE, e.message ?: "Unable to access the camera.")
        }
    }

    private fun chooseOptimalSize(choices: Array<Size>, targetW: Int, targetH: Int): Size {
        val targetPixels = targetW * targetH
        // Prefer sizes with shorter edge >= 720 and closest to target resolution (<= 2560 long edge)
        val good = choices.filter {
            min(it.width, it.height) >= 480 && max(it.width, it.height) <= 2560
        }
        val pool = if (good.isNotEmpty()) good else choices.toList()
        return pool.minByOrNull { abs(it.width * it.height - targetPixels) } ?: choices.first()
    }

    private fun createPreviewSession(camera: CameraDevice) {
        val handler = cameraHandler ?: return
        val surfaceTexture = textureView.surfaceTexture ?: return
        surfaceTexture.setDefaultBufferSize(previewSize.width, previewSize.height)
        val previewSurface = Surface(surfaceTexture)

        imageReader?.close()
        val reader = ImageReader.newInstance(captureSize.width, captureSize.height, ImageFormat.JPEG, 2)
        reader.setOnImageAvailableListener({ r ->
            val image = r.acquireLatestImage() ?: return@setOnImageAvailableListener
            try {
                val buffer = image.planes[0].buffer
                val bytes = ByteArray(buffer.remaining())
                buffer.get(bytes)
                processCapturedBytes(bytes)
            } finally {
                image.close()
            }
        }, handler)
        imageReader = reader

        val previewRequestBuilder = camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
            addTarget(previewSurface)
            set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE)
            set(CaptureRequest.CONTROL_AE_MODE, CaptureRequest.CONTROL_AE_MODE_ON)
        }

        try {
            @Suppress("DEPRECATION")
            camera.createCaptureSession(
                listOf(previewSurface, reader.surface),
                object : CameraCaptureSession.StateCallback() {
                    override fun onConfigured(session: CameraCaptureSession) {
                        if (cameraDevice == null) return
                        captureSession = session
                        try {
                            session.setRepeatingRequest(previewRequestBuilder.build(), null, handler)
                            mainHandler.post {
                                statusLabel.visibility = View.GONE
                            }
                        } catch (_: Exception) {
                            mainHandler.post {
                                finishWithError(ERR_UNAVAILABLE, "Unable to start camera preview.")
                            }
                        }
                    }

                    override fun onConfigureFailed(session: CameraCaptureSession) {
                        mainHandler.post {
                            finishWithError(ERR_UNAVAILABLE, "Unable to configure camera preview.")
                        }
                    }
                },
                handler,
            )
        } catch (_: Exception) {
            mainHandler.post {
                finishWithError(ERR_UNAVAILABLE, "Unable to start camera session.")
            }
        }
    }

    private fun configureTransform(viewWidth: Int, viewHeight: Int) {
        if (viewWidth == 0 || viewHeight == 0) return
        val matrix = Matrix()
        val rotated = sensorOrientation == 90 || sensorOrientation == 270
        val bufferW = if (rotated) previewSize.height.toFloat() else previewSize.width.toFloat()
        val bufferH = if (rotated) previewSize.width.toFloat() else previewSize.height.toFloat()

        val scale = max(viewWidth / bufferW, viewHeight / bufferH)
        val scaledW = bufferW * scale
        val scaledH = bufferH * scale
        val scaleX = scaledW / viewWidth
        val scaleY = scaledH / viewHeight

        matrix.setScale(scaleX, scaleY, viewWidth / 2f, viewHeight / 2f)
        if (facing == CameraCharacteristics.LENS_FACING_FRONT) {
            // Front camera preview is mirrored naturally by TextureView on Android portrait;
            // keep it natural selfie-mirror without double-flipping.
        }
        textureView.setTransform(matrix)
    }

    private fun switchCamera() {
        if (isCapturing || capturedFile != null) return
        facing = if (facing == CameraCharacteristics.LENS_FACING_FRONT) {
            CameraCharacteristics.LENS_FACING_BACK
        } else {
            CameraCharacteristics.LENS_FACING_FRONT
        }
        statusLabel.visibility = View.VISIBLE
        closeCamera()
        openCamera()
    }

    private fun capturePhoto() {
        val camera = cameraDevice ?: return
        val session = captureSession ?: return
        val reader = imageReader ?: return
        val handler = cameraHandler ?: return
        if (isCapturing || capturedFile != null) return
        isCapturing = true

        try {
            val captureBuilder = camera.createCaptureRequest(CameraDevice.TEMPLATE_STILL_CAPTURE).apply {
                addTarget(reader.surface)
                set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE)
                set(CaptureRequest.CONTROL_AE_MODE, CaptureRequest.CONTROL_AE_MODE_ON)
                set(CaptureRequest.JPEG_QUALITY, 92.toByte())
            }
            session.capture(captureBuilder.build(), null, handler)
        } catch (_: Exception) {
            isCapturing = false
        }
    }

    private fun processCapturedBytes(rawBytes: ByteArray) {
        try {
            val decoded = BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size)
            if (decoded == null) {
                isCapturing = false
                return
            }

            // Rotate into upright portrait coordinates and mirror front-camera selfies
            // so the submitted photo matches the live mirror preview (like Capacitor).
            val matrix = Matrix()
            val isFront = facing == CameraCharacteristics.LENS_FACING_FRONT
            val rotation = if (isFront) {
                (sensorOrientation + 360) % 360
            } else {
                sensorOrientation % 360
            }
            if (rotation != 0) {
                matrix.postRotate(rotation.toFloat())
            }
            if (isFront) {
                matrix.postScale(-1f, 1f)
            }

            var processed = Bitmap.createBitmap(
                decoded,
                0,
                0,
                decoded.width,
                decoded.height,
                matrix,
                true,
            )
            if (processed !== decoded) decoded.recycle()

            // Bound longest edge to 2048px while keeping shorter edge crisp (>= 480px)
            val maxEdge = max(processed.width, processed.height)
            if (maxEdge > 2048) {
                val scale = 2048f / maxEdge.toFloat()
                val targetW = max(480, (processed.width * scale).toInt())
                val targetH = max(480, (processed.height * scale).toInt())
                val resized = Bitmap.createScaledBitmap(processed, targetW, targetH, true)
                if (resized !== processed) processed.recycle()
                processed = resized
            }

            // Re-encoding via Bitmap.compress strips all EXIF/GPS metadata automatically.
            val outFile = File(cacheDir, "verification_capture_${System.currentTimeMillis()}.jpg")
            FileOutputStream(outFile).use { fos ->
                processed.compress(Bitmap.CompressFormat.JPEG, 90, fos)
            }

            mainHandler.post {
                isCapturing = false
                closeCamera()
                cleanupCapturedTemp()
                capturedFile = outFile
                capturedBitmap?.recycle()
                capturedBitmap = processed
                previewImage.setImageBitmap(processed)
                previewImage.visibility = View.VISIBLE
                guideOverlay.visibility = View.GONE
                bottomLiveBar.visibility = View.GONE
                switchButton.visibility = View.GONE
                bottomReviewBar.visibility = View.VISIBLE
            }
        } catch (_: Exception) {
            mainHandler.post {
                isCapturing = false
            }
        }
    }

    private fun retakePhoto() {
        cleanupCapturedTemp()
        capturedBitmap?.recycle()
        capturedBitmap = null
        previewImage.setImageBitmap(null)
        previewImage.visibility = View.GONE
        guideOverlay.visibility = View.VISIBLE
        bottomReviewBar.visibility = View.GONE
        bottomLiveBar.visibility = View.VISIBLE
        switchButton.visibility = if (hasFrontCamera && hasBackCamera) View.VISIBLE else View.GONE
        statusLabel.visibility = View.VISIBLE
        openCamera()
    }

    private fun confirmPhoto() {
        val file = capturedFile ?: return
        val data = Intent().putExtra(EXTRA_FILE_PATH, file.absolutePath)
        setResult(RESULT_OK, data)
        finish()
    }

    private fun cleanupCapturedTemp() {
        capturedFile?.let {
            try {
                it.delete()
            } catch (_: Exception) {
                // Ignore
            }
        }
        capturedFile = null
    }

    private fun closeCamera() {
        try {
            captureSession?.close()
        } catch (_: Exception) {
            // Ignore
        }
        captureSession = null
        try {
            cameraDevice?.close()
        } catch (_: Exception) {
            // Ignore
        }
        cameraDevice = null
        try {
            imageReader?.close()
        } catch (_: Exception) {
            // Ignore
        }
        imageReader = null
    }

    private fun finishWithError(code: String, message: String) {
        cleanupCapturedTemp()
        setResult(
            RESULT_ERROR,
            Intent()
                .putExtra(EXTRA_ERROR_CODE, code)
                .putExtra(EXTRA_ERROR_MESSAGE, message),
        )
        finish()
    }

    companion object {
        const val EXTRA_MODE = "mode"
        const val EXTRA_FILE_PATH = "file_path"
        const val EXTRA_ERROR_CODE = "error_code"
        const val EXTRA_ERROR_MESSAGE = "error_message"

        const val MODE_SELFIE = "selfie"
        const val MODE_ID = "id"

        const val RESULT_ERROR = RESULT_FIRST_USER + 1

        const val ERR_PERMISSION_DENIED = "PERMISSION_DENIED"
        const val ERR_NO_CAMERA = "NO_CAMERA"
        const val ERR_IN_USE = "CAMERA_IN_USE"
        const val ERR_UNAVAILABLE = "UNAVAILABLE"
    }
}

/**
 * Translucent framing guide: vertical oval for live selfie, rounded card
 * rectangle for live government ID capture.
 */
private class FrameGuideOverlay(
    context: Context,
    private val isSelfie: Boolean,
) : View(context) {
    private val scrimPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.argb(110, 0, 0, 0)
        style = Paint.Style.FILL
    }
    private val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.argb(220, 255, 255, 255)
        style = Paint.Style.STROKE
        strokeWidth = TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            2.2f,
            context.resources.displayMetrics,
        )
    }
    private val cutoutPath = Path()
    private val frameRect = RectF()

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val w = width.toFloat()
        val h = height.toFloat()
        if (w <= 0f || h <= 0f) return

        cutoutPath.reset()
        cutoutPath.fillType = Path.FillType.EVEN_ODD
        cutoutPath.addRect(0f, 0f, w, h, Path.Direction.CW)

        if (isSelfie) {
            val ovalW = w * 0.72f
            val ovalH = min(h * 0.46f, ovalW * 1.28f)
            val left = (w - ovalW) / 2f
            val top = (h - ovalH) / 2f - h * 0.04f
            frameRect.set(left, top, left + ovalW, top + ovalH)
            cutoutPath.addOval(frameRect, Path.Direction.CCW)
            canvas.drawPath(cutoutPath, scrimPaint)
            canvas.drawOval(frameRect, strokePaint)
        } else {
            val cardW = w * 0.86f
            val cardH = cardW / 1.58f
            val left = (w - cardW) / 2f
            val top = (h - cardH) / 2f - h * 0.03f
            val radius = TypedValue.applyDimension(
                TypedValue.COMPLEX_UNIT_DIP,
                16f,
                resources.displayMetrics,
            )
            frameRect.set(left, top, left + cardW, top + cardH)
            cutoutPath.addRoundRect(frameRect, radius, radius, Path.Direction.CCW)
            canvas.drawPath(cutoutPath, scrimPaint)
            canvas.drawRoundRect(frameRect, radius, radius, strokePaint)
        }
    }
}

/**
 * Self-contained circular frosted/white icon button drawn on Canvas (zero
 * external drawables or icon fonts needed).
 */
private class CircleIconButton(
    context: Context,
    private val kind: IconKind,
    private val darkBg: Boolean,
) : View(context) {
    enum class IconKind { CLOSE, SWITCH, CHECK }

    private val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = if (darkBg) Color.argb(150, 0, 0, 0) else Color.WHITE
        style = Paint.Style.FILL
    }
    private val borderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.argb(65, 255, 255, 255)
        style = Paint.Style.STROKE
        strokeWidth = TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            1f,
            context.resources.displayMetrics,
        )
    }
    private val iconPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = if (darkBg) Color.WHITE else Color.BLACK
        style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
        strokeWidth = TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            2.2f,
            context.resources.displayMetrics,
        )
    }

    init {
        isClickable = true
        isFocusable = true
    }

    override fun onDraw(canvas: Canvas) {
        val cx = width / 2f
        val cy = height / 2f
        val r = min(cx, cy) - 1f
        canvas.drawCircle(cx, cy, r, bgPaint)
        if (darkBg) canvas.drawCircle(cx, cy, r, borderPaint)

        val s = r * 0.42f
        when (kind) {
            IconKind.CLOSE -> {
                canvas.drawLine(cx - s, cy - s, cx + s, cy + s, iconPaint)
                canvas.drawLine(cx + s, cy - s, cx - s, cy + s, iconPaint)
            }
            IconKind.CHECK -> {
                val p = Path().apply {
                    moveTo(cx - s * 1.05f, cy + s * 0.05f)
                    lineTo(cx - s * 0.22f, cy + s * 0.85f)
                    lineTo(cx + s * 1.1f, cy - s * 0.72f)
                }
                canvas.drawPath(p, iconPaint)
            }
            IconKind.SWITCH -> {
                val arc = RectF(cx - s, cy - s, cx + s, cy + s)
                canvas.drawArc(arc, -150f, 130f, false, iconPaint)
                canvas.drawArc(arc, 30f, 130f, false, iconPaint)
                // Arrowheads
                val a = s * 0.36f
                canvas.drawLine(cx + s * 0.85f, cy - s * 0.35f, cx + s * 0.85f - a, cy - s * 0.35f - a * 0.35f, iconPaint)
                canvas.drawLine(cx + s * 0.85f, cy - s * 0.35f, cx + s * 0.85f + a * 0.2f, cy - s * 0.35f - a, iconPaint)
                canvas.drawLine(cx - s * 0.85f, cy + s * 0.35f, cx - s * 0.85f + a, cy + s * 0.35f + a * 0.35f, iconPaint)
                canvas.drawLine(cx - s * 0.85f, cy + s * 0.35f, cx - s * 0.85f - a * 0.2f, cy + s * 0.35f + a, iconPaint)
            }
        }
    }
}
