package app.meetifyy

import android.os.Bundle
import android.os.SystemClock
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.renderer.FlutterUiDisplayListener

/**
 * The app's only activity.
 *
 * Launch sequence (mirrors the Capacitor app's MainActivity, minus the WebView
 * workarounds):
 *  1. Pick the launch theme from the user's saved theme choice, before the
 *     splash is installed (SystemUiTheme.applyLaunchTheme).
 *  2. Hold the system splash until Flutter has rasterised its first frame. The
 *     Dart side defers that first frame until auth is decided and the first
 *     screen has its data (core/lifecycle/first_frame_gate.dart), so the splash lifts
 *     straight onto real content. A 5 s cap makes sure it can never stay up
 *     for good.
 *  3. Exit: logo first, then background (SplashExit).
 *
 * Unlike the WebView there is no blank first frame, no lost renderer and no
 * white repaint on return, so ReturnCover and the renderer recovery are gone.
 */
class MainActivity : FlutterActivity() {

    @Volatile
    private var flutterUiDisplayed = false
    private var splashDeadline = 0L

    private val uiDisplayListener = object : FlutterUiDisplayListener {
        override fun onFlutterUiDisplayed() {
            flutterUiDisplayed = true
        }

        override fun onFlutterUiNoLongerDisplayed() = Unit
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // Before anything else: the stored session is decrypted while the
        // engine starts, so Dart finds it ready (SessionVault).
        SessionVault.preload(this)
        SystemUiTheme.applyLaunchTheme(this)
        val splash = installSplashScreen()
        splashDeadline = SystemClock.uptimeMillis() + SPLASH_TIMEOUT_MS
        splash.setKeepOnScreenCondition {
            !flutterUiDisplayed && SystemClock.uptimeMillis() < splashDeadline
        }
        splash.setOnExitAnimationListener(SplashExit::play)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val renderer = flutterEngine.renderer
        renderer.addIsDisplayingFlutterUiListener(uiDisplayListener)
        if (renderer.isDisplayingFlutterUi) flutterUiDisplayed = true
        SystemUiChannel.register(this, flutterEngine.dartExecutor.binaryMessenger)
        SessionChannel.register(this, flutterEngine.dartExecutor.binaryMessenger)
        KeyboardChannel.register(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        flutterEngine.renderer.removeIsDisplayingFlutterUiListener(uiDisplayListener)
        SystemUiChannel.unregister(flutterEngine.dartExecutor.binaryMessenger)
        SessionChannel.unregister(flutterEngine.dartExecutor.binaryMessenger)
        KeyboardChannel.unregister()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onStop() {
        super.onStop()
        // Hand the theme choice to the system for the next cold start's splash
        // only now, never while visible: a night-mode change on the visible
        // activity would re-tint the bars in the middle of the theme reveal.
        SystemUiTheme.syncSystemNightMode(this, SystemUiTheme.savedMode(this))
    }

    private companion object {
        /** Same backstop as the Capacitor app's SPLASH_TIMEOUT_MS. */
        const val SPLASH_TIMEOUT_MS = 5000L
    }
}
