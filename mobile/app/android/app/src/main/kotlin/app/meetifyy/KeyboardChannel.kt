package app.meetifyy

import android.app.Activity
import android.view.View
import android.view.animation.Interpolator
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsAnimationCompat
import androidx.core.view.WindowInsetsCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Tells Dart about each keyboard (IME) animation as it starts, so the app can
 * move its keyboard surfaces with the keyboard instead of after it (R-16,
 * mobile/docs/03-architecture.md §12). The Capacitor app does the same with
 * one `meetifyy:ime` event per transition (SystemUiPlugin.java).
 *
 * Flutter's own inset reaches the screen one or two frames after the
 * keyboard's position for that frame, so a sheet following it trails the
 * keyboard. From one `start` message Dart can compute the keyboard's position
 * for each of its frames.
 *
 * Messages (Dart ← native, method calls on `app.meetifyy/keyboard`):
 *  start {from, to, duration, startedAt, curve}: heights in physical pixels
 *    from the bottom of the window (the IME inset, navigation bar included),
 *    duration in ms (0 = no animation), startedAt from System.nanoTime() (the
 *    clock Flutter's frame times come from), curve = the animation's
 *    interpolator sampled at [CURVE_SAMPLES] + 1 even points, or null.
 *  end {height}: the last running animation finished; the keyboard's height now.
 *
 * The callback sits on the decor view and lets the animation through to the
 * views below, so FlutterView's own callback (its per-frame insets) still runs.
 */
object KeyboardChannel {
    const val NAME = "app.meetifyy/keyboard"

    /** 64 intervals: the IME curve, read back by linear interpolation, is within 0.1 % of itself. */
    private const val CURVE_SAMPLES = 64

    private var channel: MethodChannel? = null
    private var root: View? = null

    fun register(activity: Activity, messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, NAME)
        val decor = activity.window.decorView
        root = decor
        ViewCompat.setWindowInsetsAnimationCallback(decor, callback)
    }

    fun unregister() {
        root?.let { ViewCompat.setWindowInsetsAnimationCallback(it, null) }
        root = null
        channel = null
    }

    private fun imeHeight(): Int {
        val insets = root?.let(ViewCompat::getRootWindowInsets) ?: return 0
        if (!insets.isVisible(WindowInsetsCompat.Type.ime())) return 0
        return insets.getInsets(WindowInsetsCompat.Type.ime()).bottom
    }

    private fun sample(interpolator: Interpolator?): List<Double>? {
        if (interpolator == null) return null
        return (0..CURVE_SAMPLES).map { i ->
            interpolator.getInterpolation(i.toFloat() / CURVE_SAMPLES).toDouble()
        }
    }

    private val callback = object : WindowInsetsAnimationCompat.Callback(DISPATCH_MODE_CONTINUE_ON_SUBTREE) {
        private var from = 0

        /** IME animations started and not ended: a reversal starts the next before the last ends. */
        private var running = 0

        private fun isIme(animation: WindowInsetsAnimationCompat) =
            animation.typeMask and WindowInsetsCompat.Type.ime() != 0

        override fun onPrepare(animation: WindowInsetsAnimationCompat) {
            if (isIme(animation)) from = imeHeight()
        }

        override fun onStart(
            animation: WindowInsetsAnimationCompat,
            bounds: WindowInsetsAnimationCompat.BoundsCompat,
        ): WindowInsetsAnimationCompat.BoundsCompat {
            if (!isIme(animation)) return bounds
            running++
            // The insets dispatched between onPrepare and here are the END state.
            channel?.invokeMethod(
                "start",
                mapOf(
                    "from" to from,
                    "to" to imeHeight(),
                    "duration" to animation.durationMillis,
                    "startedAt" to System.nanoTime(),
                    "curve" to sample(animation.interpolator),
                ),
            )
            return bounds
        }

        override fun onProgress(
            insets: WindowInsetsCompat,
            runningAnimations: MutableList<WindowInsetsAnimationCompat>,
        ): WindowInsetsCompat = insets

        override fun onEnd(animation: WindowInsetsAnimationCompat) {
            if (!isIme(animation)) return
            running = (running - 1).coerceAtLeast(0)
            // Only the last one: an earlier one ending must not stop its successor.
            if (running == 0) channel?.invokeMethod("end", mapOf("height" to imeHeight()))
        }
    }
}
