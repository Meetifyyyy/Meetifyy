package app.meetifyy

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Native Android verification camera bridge (`app.meetifyy/verification_camera`).
 *
 * Handles runtime `CAMERA` permission, launches [VerificationCameraActivity]
 * for live selfie / government ID capture, returns JPEG bytes directly to Dart
 * (cleaning up the temp file immediately), and exposes `openAppSettings` when
 * camera access is blocked in system settings.
 */
object VerificationCameraChannel : MethodChannel.MethodCallHandler {
    private const val CHANNEL = "app.meetifyy/verification_camera"
    private const val REQ_CAMERA_PERMISSION = 6003
    private const val REQ_CAMERA_CAPTURE = 6004

    private var channel: MethodChannel? = null
    private var activity: Activity? = null

    private var pendingPermResult: MethodChannel.Result? = null
    private var pendingPermMode: String = VerificationCameraActivity.MODE_SELFIE
    private var pendingCaptureResult: MethodChannel.Result? = null

    fun register(activity: Activity, messenger: BinaryMessenger) {
        this.activity = activity
        channel = MethodChannel(messenger, CHANNEL).also {
            it.setMethodCallHandler(this)
        }
    }

    fun unregister() {
        pendingPermResult?.error("CANCELLED", "Camera request cancelled.", null)
        pendingPermResult = null
        pendingCaptureResult?.error("CANCELLED", "Camera capture cancelled.", null)
        pendingCaptureResult = null
        channel?.setMethodCallHandler(null)
        channel = null
        activity = null
    }

    fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != REQ_CAMERA_PERMISSION) return false
        val result = pendingPermResult ?: return true
        val mode = pendingPermMode
        pendingPermResult = null
        val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        if (!granted) {
            result.error(
                "PERMISSION_DENIED",
                "Camera access is off for Meetifyy. Allow it in your phone’s Settings → Apps → Meetifyy → Permissions, then retry.",
                null,
            )
            return true
        }
        launchCaptureActivity(result, mode)
        return true
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQ_CAMERA_CAPTURE) return false
        val result = pendingCaptureResult ?: return true
        pendingCaptureResult = null

        if (resultCode == Activity.RESULT_CANCELED) {
            result.success(null)
            return true
        }

        if (resultCode == VerificationCameraActivity.RESULT_ERROR) {
            val code = data?.getStringExtra(VerificationCameraActivity.EXTRA_ERROR_CODE) ?: "UNAVAILABLE"
            val msg = data?.getStringExtra(VerificationCameraActivity.EXTRA_ERROR_MESSAGE)
                ?: "Unable to access the camera."
            result.error(code, msg, null)
            return true
        }

        val path = data?.getStringExtra(VerificationCameraActivity.EXTRA_FILE_PATH)
        if (path.isNullOrEmpty()) {
            result.error("CAPTURE_FAILED", "Failed to process captured image. Please try again.", null)
            return true
        }

        val file = File(path)
        try {
            val bytes = file.readBytes()
            result.success(bytes)
        } catch (_: Exception) {
            result.error("CAPTURE_FAILED", "Failed to process captured image. Please try again.", null)
        } finally {
            try {
                file.delete()
            } catch (_: Exception) {
                // Ignore cleanup errors.
            }
        }
        return true
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val act = activity
        if (act == null) {
            result.error("NO_ACTIVITY", "Activity unavailable.", null)
            return
        }
        when (call.method) {
            "capture" -> {
                val mode = call.argument<String>("mode") ?: VerificationCameraActivity.MODE_SELFIE
                val hasPerm = ContextCompat.checkSelfPermission(act, Manifest.permission.CAMERA) ==
                    PackageManager.PERMISSION_GRANTED
                if (hasPerm) {
                    launchCaptureActivity(result, mode)
                } else {
                    pendingPermResult?.error("CANCELLED", "Superseded by a newer request.", null)
                    pendingPermResult = result
                    pendingPermMode = mode
                    ActivityCompat.requestPermissions(
                        act,
                        arrayOf(Manifest.permission.CAMERA),
                        REQ_CAMERA_PERMISSION,
                    )
                }
            }
            "openAppSettings" -> {
                try {
                    val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                        data = Uri.fromParts("package", act.packageName, null)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    act.startActivity(intent)
                    result.success(true)
                } catch (_: Exception) {
                    result.success(false)
                }
            }
            else -> result.notImplemented()
        }
    }

    @Suppress("DEPRECATION")
    private fun launchCaptureActivity(result: MethodChannel.Result, mode: String) {
        val act = activity
        if (act == null) {
            result.error("NO_ACTIVITY", "Activity unavailable.", null)
            return
        }
        pendingCaptureResult?.error("CANCELLED", "Superseded by a newer request.", null)
        pendingCaptureResult = result
        try {
            val intent = Intent(act, VerificationCameraActivity::class.java).apply {
                putExtra(VerificationCameraActivity.EXTRA_MODE, mode)
            }
            act.startActivityForResult(intent, REQ_CAMERA_CAPTURE)
        } catch (e: Exception) {
            pendingCaptureResult = null
            result.error("UNAVAILABLE", e.message ?: "Unable to start camera.", null)
        }
    }
}
