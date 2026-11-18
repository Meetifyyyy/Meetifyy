package app.meetifyy

import android.view.animation.DecelerateInterpolator
import androidx.core.splashscreen.SplashScreenViewProvider

/**
 * The splash's exit: the logo shrinks slightly and fades, then the background
 * fades to reveal the first Flutter frame. Numbers copied from the Capacitor
 * app's MainActivity (SPLASH_ICON_EXIT_*, SPLASH_BACKGROUND_*), so the first
 * motion a user sees is the same.
 */
object SplashExit {
    private const val ICON_EXIT_MS = 100L
    private const val ICON_EXIT_SCALE = 0.92f
    private const val BACKGROUND_DELAY_MS = 55L
    private const val BACKGROUND_EXIT_MS = 170L

    fun play(provider: SplashScreenViewProvider) {
        // A splash shown without its icon (e.g. a launch the system decided to
        // show plain) has no icon view; the background still exits.
        val icon = runCatching { provider.iconView }.getOrNull()
        icon?.animate()
            ?.alpha(0f)
            ?.scaleX(ICON_EXIT_SCALE)
            ?.scaleY(ICON_EXIT_SCALE)
            ?.setDuration(ICON_EXIT_MS)
            ?.setInterpolator(DecelerateInterpolator())
            ?.start()

        provider.view.animate()
            .alpha(0f)
            .setStartDelay(BACKGROUND_DELAY_MS)
            .setDuration(BACKGROUND_EXIT_MS)
            .setInterpolator(DecelerateInterpolator())
            .withEndAction { provider.remove() }
            .start()
    }
}
