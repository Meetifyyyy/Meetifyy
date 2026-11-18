package app.meetifyy

import android.app.Activity
import android.app.UiModeManager
import android.content.Context
import android.content.res.Configuration
import android.os.Build

/**
 * The user's theme choice as the native launch path needs it.
 *
 * Stored in the same SharedPreferences file and keys as the Capacitor app
 * (SystemUiHelper: "meetifyy.systemui", "theme", "preferenceSet",
 * "systemNightMode"). The Flutter app replaces the Capacitor app in place, so
 * an existing user's choice carries over to the very first splash after the
 * update with no migration step.
 *
 * Rule (unchanged): an explicit "light" or "dark" wins; "system" or no choice
 * follows the device.
 */
object SystemUiTheme {
    private const val PREFS = "meetifyy.systemui"
    private const val KEY_THEME = "theme"
    private const val KEY_PREFERENCE_SET = "preferenceSet"
    private const val KEY_SYSTEM_NIGHT_MODE = "systemNightMode"

    const val MODE_LIGHT = "light"
    const val MODE_DARK = "dark"
    const val MODE_SYSTEM = "system"

    data class Resolved(val isDark: Boolean, val mode: String, val preferenceSet: Boolean)

    private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /** "light", "dark" or "system". */
    fun savedMode(context: Context): String {
        val prefs = prefs(context)
        if (!prefs.getBoolean(KEY_PREFERENCE_SET, false)) return MODE_SYSTEM
        return when (prefs.getString(KEY_THEME, MODE_SYSTEM)?.lowercase()) {
            MODE_DARK -> MODE_DARK
            MODE_LIGHT -> MODE_LIGHT
            else -> MODE_SYSTEM
        }
    }

    /** Called from Dart when the user picks a theme. Applied to the system at onStop. */
    fun saveMode(context: Context, mode: String) {
        val normalised = when (mode.lowercase()) {
            MODE_DARK -> MODE_DARK
            MODE_LIGHT -> MODE_LIGHT
            else -> MODE_SYSTEM
        }
        prefs(context).edit()
            .putString(KEY_THEME, normalised)
            .putBoolean(KEY_PREFERENCE_SET, normalised != MODE_SYSTEM)
            .apply()
    }

    fun resolve(context: Context): Resolved {
        val mode = savedMode(context)
        val deviceIsDark = (context.resources.configuration.uiMode and
            Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
        return when (mode) {
            MODE_DARK -> Resolved(isDark = true, mode = mode, preferenceSet = true)
            MODE_LIGHT -> Resolved(isDark = false, mode = mode, preferenceSet = true)
            else -> Resolved(isDark = deviceIsDark, mode = MODE_SYSTEM, preferenceSet = false)
        }
    }

    /** Before installSplashScreen() and super.onCreate(). */
    fun applyLaunchTheme(activity: Activity) {
        val theme = resolve(activity)
        syncSystemNightMode(activity, theme.mode)
        activity.setTheme(if (theme.isDark) R.style.LaunchTheme_Dark else R.style.LaunchTheme_Light)
    }

    /**
     * Tells the system which theme this app is in (Android 12+), so the next
     * cold start's splash (drawn by the system before any app code runs) uses
     * the user's choice from its first frame. Only called when the value
     * changed: each call is a configuration change for the running activity.
     */
    fun syncSystemNightMode(context: Context, mode: String) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        val uiMode = context.getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager ?: return
        val wanted = when (mode) {
            MODE_DARK -> UiModeManager.MODE_NIGHT_YES
            MODE_LIGHT -> UiModeManager.MODE_NIGHT_NO
            else -> UiModeManager.MODE_NIGHT_AUTO
        }
        val prefs = prefs(context)
        if (prefs.getInt(KEY_SYSTEM_NIGHT_MODE, -1) == wanted) return
        try {
            uiMode.setApplicationNightMode(wanted)
            prefs.edit().putInt(KEY_SYSTEM_NIGHT_MODE, wanted).apply()
        } catch (_: RuntimeException) {
            // A vendor build that refuses it keeps the previous behaviour.
        }
    }
}
