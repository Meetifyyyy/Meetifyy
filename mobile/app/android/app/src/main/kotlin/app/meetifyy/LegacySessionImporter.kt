package app.meetifyy

import android.content.Context
import android.content.SharedPreferences
import android.util.Base64
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import org.json.JSONObject
import org.json.JSONTokener

/**
 * Keeps a Capacitor user signed in across the update to this app (Q-02, owner
 * 2026-11-25): a one-time import of the credentials the Capacitor app stored.
 *
 * The Capacitor app kept them with @aparajita/capacitor-secure-storage:
 *  - preferences file `WSSecureStorageSharedPreferences`, one entry per key,
 *    named `capacitor-storage_<key>`;
 *  - each value `base64(ciphertext) + U+0010 + base64(iv)` (no padding, no
 *    wrap), AES/GCM with a 128-bit tag and no associated data, under an
 *    AndroidKeyStore key whose alias is that same prefixed name;
 *  - the plaintext is the value JSON-encoded (a token is stored as `"..."`).
 * Its keys (frontend/src/platform/capacitor/sessionSource.js):
 * `mf.session.refresh`, `mf.session.id` and `mf.session.access`.
 *
 * Only the refresh token and the session id are carried over. They go into
 * the vault's session slot with an access token that is already expired, so
 * the first launch does an ordinary refresh (`POST /api/auth/session/refresh`,
 * the same call with the same body the Capacitor app made), which also brings
 * the profile. If the server no longer accepts the token, that refresh signs
 * the user out as any expired session would.
 *
 * Whatever happens, the old credentials, their Keystore keys and the
 * WebView's data are removed afterwards: a token that could not be read is of
 * no use, and one left behind is a live credential on disk with no owner.
 * Runs on the vault's worker, before the launch read, at most once per
 * install (an empty legacy file is the "done" state).
 */
object LegacySessionImporter {
    private const val PREFS = "WSSecureStorageSharedPreferences"
    private const val PREFIX = "capacitor-storage_"
    private const val REFRESH = PREFIX + "mf.session.refresh"
    private const val SESSION_ID = PREFIX + "mf.session.id"
    private const val SEPARATOR = '\u0010'
    private const val BASE64_FLAGS = Base64.NO_PADDING or Base64.NO_WRAP

    /** What happened, for the log line and the device check. */
    enum class Outcome { NOTHING_TO_IMPORT, IMPORTED, KEPT_EXISTING_SESSION, UNREADABLE }

    /**
     * Imports into [writeSession] (the vault's session slot) when [hasSession]
     * is false, then erases the legacy data. Never throws.
     */
    fun run(context: Context, hasSession: Boolean, writeSession: (String) -> Unit): Outcome {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val legacyFiles = webViewData(context).filter { it.exists() }
        if (prefs.all.isEmpty() && legacyFiles.isEmpty()) return Outcome.NOTHING_TO_IMPORT

        var outcome = Outcome.NOTHING_TO_IMPORT
        try {
            if (prefs.contains(REFRESH)) {
                outcome = if (hasSession) {
                    Outcome.KEPT_EXISTING_SESSION
                } else {
                    val refresh = readValue(prefs, REFRESH)
                    if (refresh.isNullOrEmpty()) {
                        Outcome.UNREADABLE
                    } else {
                        val session = JSONObject()
                            .put("a", "")
                            .put("e", 0)
                            .put("r", refresh)
                        readValue(prefs, SESSION_ID)?.takeIf { it.isNotEmpty() }?.let { session.put("s", it) }
                        writeSession(session.toString())
                        Outcome.IMPORTED
                    }
                }
            }
        } catch (_: Exception) {
            outcome = Outcome.UNREADABLE
        } finally {
            erase(prefs)
            legacyFiles.forEach { runCatching { it.deleteRecursively() } }
        }
        android.util.Log.i("Meetifyy", "Capacitor session import: $outcome")
        return outcome
    }

    /** The decrypted, JSON-decoded string under [prefixedKey], or null. */
    private fun readValue(prefs: SharedPreferences, prefixedKey: String): String? {
        val stored = prefs.getString(prefixedKey, null) ?: return null
        val cut = stored.indexOf(SEPARATOR)
        if (cut <= 0 || cut == stored.length - 1) return null
        val data = Base64.decode(stored.substring(0, cut), BASE64_FLAGS)
        val iv = Base64.decode(stored.substring(cut + 1), BASE64_FLAGS)
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val entry = keyStore.getEntry(prefixedKey, null) as? KeyStore.SecretKeyEntry ?: return null
        val key: SecretKey = entry.secretKey
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, iv))
        val json = String(cipher.doFinal(data), Charsets.UTF_8)
        return JSONTokener(json).nextValue() as? String
    }

    /** Every legacy entry and its Keystore key. */
    private fun erase(prefs: SharedPreferences) {
        runCatching {
            val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            for (alias in keyStore.aliases().toList()) {
                if (alias.startsWith(PREFIX)) runCatching { keyStore.deleteEntry(alias) }
            }
        }
        runCatching { prefs.edit().clear().commit() }
    }

    /**
     * What the Capacitor app's WebView left on disk (its local storage,
     * IndexedDB, service worker and HTTP caches). Nothing in this app uses a
     * WebView, so it is dead weight, and it may hold the old app's cached
     * pages and messages.
     */
    private fun webViewData(context: Context): List<File> {
        val data = File(context.applicationInfo.dataDir)
        return listOf(
            File(data, "app_webview"),
            File(context.cacheDir, "WebView"),
            File(context.cacheDir, "Crash Reports"),
            File(data, "shared_prefs/CapacitorStorage.xml"),
            File(data, "shared_prefs/CapWebViewSettings.xml"),
            File(data, "shared_prefs/WebViewChromiumPrefs.xml"),
            File(data, "shared_prefs/AwOriginVisitLoggerPrefs.xml"),
        )
    }
}
