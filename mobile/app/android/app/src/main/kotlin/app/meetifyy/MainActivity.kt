package app.meetifyy

import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.view.Display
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
        requestHighestRefreshRate()
        PushChannel.handleIntent(intent)
        DeepLinkChannel.handleIntent(intent)
    }

    override fun onResume() {
        super.onResume()
        requestHighestRefreshRate()
    }

    /**
     * Asks the platform compositor for the display's highest same-resolution
     * refresh mode (90/120 Hz on high-refresh panels) so OEMs that default
     * non-whitelisted apps to 60 Hz run at the device's native rate.
     */
    private fun requestHighestRefreshRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        val activeDisplay: Display = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            display ?: return
        } else {
            @Suppress("DEPRECATION")
            windowManager.defaultDisplay ?: return
        }
        val current = activeDisplay.mode
        val best = activeDisplay.supportedModes
            .asSequence()
            .filter { it.physicalWidth == current.physicalWidth && it.physicalHeight == current.physicalHeight }
            .maxByOrNull { it.refreshRate }
            ?: return
        val attrs = window.attributes
        if (attrs.preferredDisplayModeId != best.modeId) {
            attrs.preferredDisplayModeId = best.modeId
            window.attributes = attrs
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        PushChannel.handleIntent(intent)
        DeepLinkChannel.handleIntent(intent)
    }

    /**
     * A search left running when the app was closed kept its engine alive in
     * BackgroundSearchService; reopening takes it back, so the app returns to
     * that search instead of starting a second engine.
     */
    override fun provideFlutterEngine(context: Context): FlutterEngine? =
        BackgroundSearchService.takeRetainedEngine()

    /**
     * Closing the app during a search keeps the engine (and the socket that
     * holds the search) running headless. See BackgroundSearchService.
     */
    override fun shouldDestroyEngineWithHost(): Boolean {
        val engine = flutterEngine ?: return true
        if (isChangingConfigurations) return super.shouldDestroyEngineWithHost()
        return !BackgroundSearchService.retainEngine(engine)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val renderer = flutterEngine.renderer
        renderer.addIsDisplayingFlutterUiListener(uiDisplayListener)
        if (renderer.isDisplayingFlutterUi) flutterUiDisplayed = true
        SystemUiChannel.register(this, flutterEngine.dartExecutor.binaryMessenger)
        SessionChannel.register(this, flutterEngine.dartExecutor.binaryMessenger)
        KeyboardChannel.register(this, flutterEngine.dartExecutor.binaryMessenger)
        VoiceChannel.register(this, flutterEngine.dartExecutor.binaryMessenger)
        PushChannel.register(this, flutterEngine.dartExecutor.binaryMessenger)
        DeepLinkChannel.register(flutterEngine.dartExecutor.binaryMessenger)
        LocationChannel.register(this, flutterEngine.dartExecutor.binaryMessenger)
        VerificationCameraChannel.register(this, flutterEngine.dartExecutor.binaryMessenger)
        ImageEncodeChannel.register(flutterEngine.dartExecutor.binaryMessenger)
        InstagramStoriesChannel.register(this, flutterEngine.dartExecutor.binaryMessenger)
        BackgroundSearchChannel.register(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        flutterEngine.renderer.removeIsDisplayingFlutterUiListener(uiDisplayListener)
        SystemUiChannel.unregister(flutterEngine.dartExecutor.binaryMessenger)
        SessionChannel.unregister(flutterEngine.dartExecutor.binaryMessenger)
        KeyboardChannel.unregister()
        VoiceChannel.unregister()
        PushChannel.unregister()
        DeepLinkChannel.unregister()
        LocationChannel.unregister()
        VerificationCameraChannel.unregister()
        ImageEncodeChannel.unregister()
        InstagramStoriesChannel.unregister()
        // Kept while a search runs: the notification's Stop must still reach
        // a headless engine after the app is closed. The next activity
        // re-registers it on the same or a new engine.
        if (!BackgroundSearchService.running) BackgroundSearchChannel.unregister()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (VoiceChannel.onRequestPermissionsResult(requestCode, grantResults)) return
        if (PushChannel.onRequestPermissionsResult(requestCode, grantResults)) return
        if (LocationChannel.onRequestPermissionsResult(requestCode, grantResults)) return
        if (VerificationCameraChannel.onRequestPermissionsResult(requestCode, grantResults)) return
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (VerificationCameraChannel.onActivityResult(requestCode, resultCode, data)) return
        super.onActivityResult(requestCode, resultCode, data)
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
