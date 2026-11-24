package app.meetifyy

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Direct native Android location bridge for Instant Match proximity matching
 * (`app.meetifyy/location`). Avoids third-party geolocation plugin wrappers and
 * matches `useGPSLocation.js` semantics (8 s timeout, fine/coarse permission).
 */
object LocationChannel : MethodChannel.MethodCallHandler {
    private const val CHANNEL = "app.meetifyy/location"
    private const val REQ_LOCATION = 4019
    private const val DEFAULT_TIMEOUT_MS = 8000L
    private const val FRESH_CACHE_MS = 30_000L

    private var channel: MethodChannel? = null
    private var activity: Activity? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    private var pendingPermResult: MethodChannel.Result? = null
    private var pendingPermTimeoutMs: Long = DEFAULT_TIMEOUT_MS
    private var activeCancel: CancellationSignal? = null
    private var activeListener: LocationListener? = null
    private var activeTimeoutRunnable: Runnable? = null

    fun register(activity: Activity, messenger: BinaryMessenger) {
        this.activity = activity
        channel = MethodChannel(messenger, CHANNEL).also {
            it.setMethodCallHandler(this)
        }
    }

    fun unregister() {
        cancelInFlight()
        pendingPermResult?.let {
            it.error("CANCELLED", "Location request cancelled.", null)
            pendingPermResult = null
        }
        channel?.setMethodCallHandler(null)
        channel = null
        activity = null
    }

    fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != REQ_LOCATION) return false
        val result = pendingPermResult ?: return true
        val timeoutMs = pendingPermTimeoutMs
        pendingPermResult = null
        val granted = grantResults.any { it == PackageManager.PERMISSION_GRANTED }
        if (!granted) {
            result.error("PERMISSION_DENIED", "Location permission denied.", null)
            return true
        }
        fetchCurrentLocation(result, timeoutMs)
        return true
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getCurrentPosition" -> {
                val act = activity
                if (act == null) {
                    result.error("NO_ACTIVITY", "Activity unavailable.", null)
                    return
                }
                val timeoutMs = (call.argument<Number>("timeoutMs")?.toLong() ?: DEFAULT_TIMEOUT_MS)
                    .coerceIn(1500L, 20_000L)
                if (hasLocationPermission(act)) {
                    fetchCurrentLocation(result, timeoutMs)
                } else {
                    pendingPermResult?.error("CANCELLED", "Superseded by a newer request.", null)
                    pendingPermResult = result
                    pendingPermTimeoutMs = timeoutMs
                    ActivityCompat.requestPermissions(
                        act,
                        arrayOf(
                            Manifest.permission.ACCESS_FINE_LOCATION,
                            Manifest.permission.ACCESS_COARSE_LOCATION,
                        ),
                        REQ_LOCATION,
                    )
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun hasLocationPermission(context: Context): Boolean {
        return ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED ||
            ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_COARSE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
    }

    @SuppressLint("MissingPermission")
    private fun fetchCurrentLocation(result: MethodChannel.Result, timeoutMs: Long) {
        val act = activity
        if (act == null) {
            result.error("NO_ACTIVITY", "Activity unavailable.", null)
            return
        }
        val lm = act.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
        if (lm == null) {
            result.error("UNAVAILABLE", "Location service unavailable.", null)
            return
        }

        val provider = pickProvider(lm)
        if (provider == null) {
            result.error("LOCATION_DISABLED", "Location services are turned off.", null)
            return
        }

        // Fast path: recent cached fix (< 30 s old) avoids stalling indoors.
        val cached = bestLastKnown(lm)
        val now = System.currentTimeMillis()
        if (cached != null && now - cached.time in 0..FRESH_CACHE_MS) {
            result.success(mapOf("latitude" to cached.latitude, "longitude" to cached.longitude))
            return
        }

        cancelInFlight()
        var completed = false
        fun finishSuccess(loc: Location) {
            if (completed) return
            completed = true
            cancelInFlight()
            result.success(mapOf("latitude" to loc.latitude, "longitude" to loc.longitude))
        }
        fun finishError(code: String, message: String) {
            if (completed) return
            completed = true
            cancelInFlight()
            val fallback = bestLastKnown(lm)
            if (code == "TIMEOUT" && fallback != null) {
                result.success(mapOf("latitude" to fallback.latitude, "longitude" to fallback.longitude))
            } else {
                result.error(code, message, null)
            }
        }

        val timeoutTask = Runnable { finishError("TIMEOUT", "Couldn't get your location in time.") }
        activeTimeoutRunnable = timeoutTask
        mainHandler.postDelayed(timeoutTask, timeoutMs)

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val signal = CancellationSignal()
                activeCancel = signal
                lm.getCurrentLocation(
                    provider,
                    signal,
                    act.mainExecutor,
                ) { location ->
                    if (location != null) {
                        finishSuccess(location)
                    } else {
                        finishError("UNAVAILABLE", "Couldn't determine your current location.")
                    }
                }
            } else {
                val listener = object : LocationListener {
                    override fun onLocationChanged(location: Location) {
                        finishSuccess(location)
                    }
                    override fun onProviderDisabled(provider: String) = Unit
                    override fun onProviderEnabled(provider: String) = Unit
                }
                activeListener = listener
                @Suppress("DEPRECATION")
                lm.requestSingleUpdate(provider, listener, Looper.getMainLooper())
            }
        } catch (e: SecurityException) {
            finishError("PERMISSION_DENIED", e.message ?: "Location permission denied.")
        } catch (e: Exception) {
            finishError("UNAVAILABLE", e.message ?: "Couldn't determine your current location.")
        }
    }

    private fun pickProvider(lm: LocationManager): String? {
        val candidates = listOf(
            LocationManager.FUSED_PROVIDER,
            LocationManager.GPS_PROVIDER,
            LocationManager.NETWORK_PROVIDER,
        )
        for (name in candidates) {
            try {
                if (lm.isProviderEnabled(name)) return name
            } catch (_: IllegalArgumentException) {
                // Provider unavailable on this device/API level.
            } catch (_: SecurityException) {
                // Ignore provider check error.
            }
        }
        return null
    }

    @SuppressLint("MissingPermission")
    private fun bestLastKnown(lm: LocationManager): Location? {
        val providers = listOf(
            LocationManager.GPS_PROVIDER,
            LocationManager.NETWORK_PROVIDER,
            LocationManager.PASSIVE_PROVIDER,
        )
        var best: Location? = null
        for (p in providers) {
            val loc = try {
                lm.getLastKnownLocation(p)
            } catch (_: Exception) {
                null
            } ?: continue
            if (best == null || loc.time > best.time) {
                best = loc
            }
        }
        return best
    }

    private fun cancelInFlight() {
        activeTimeoutRunnable?.let { mainHandler.removeCallbacks(it) }
        activeTimeoutRunnable = null
        activeCancel?.cancel()
        activeCancel = null
        activeListener?.let { listener ->
            try {
                val lm = activity?.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
                lm?.removeUpdates(listener)
            } catch (_: Exception) {
                // Ignore cleanup error.
            }
        }
        activeListener = null
    }
}
