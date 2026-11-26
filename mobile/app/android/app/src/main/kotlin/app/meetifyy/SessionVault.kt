package app.meetifyy

import android.content.Context
import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.Future
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * The signed-in session at rest: the token pair and the saved profile, each
 * encrypted with AES-256-GCM under a key that never leaves the Android
 * Keystore (no user authentication, so a refresh can run while the screen is
 * locked). Each value is stored as `v1:<iv>:<ciphertext>` (Base64) in a
 * private preferences file, with its slot name as associated data, so a value
 * cannot be moved to the other slot. The file is excluded from backup
 * (allowBackup="false" and the backup rules).
 *
 * Every operation runs on one background thread, in order. [preload] starts
 * reading both values as the activity is created, about 0.7 s before Dart
 * runs, so the first frame's sign-in decision does not wait for the Keystore.
 * Writes are committed to disk before they report success (a rotated refresh
 * token used before it is stored, then lost to a kill, would revoke the
 * session family). A value that cannot be decrypted (a reset Keystore, a
 * corrupt entry) is removed and read as absent: the user signs in again
 * rather than the app failing to start.
 */
object SessionVault {
    const val SESSION = "meetifyy.session.v1"
    const val PROFILE = "meetifyy.profile.v1"
    val SLOTS = setOf(SESSION, PROFILE)

    private const val PREFS = "meetifyy_vault"
    private const val KEY_ALIAS = "meetifyy.vault.v1"
    private const val TRANSFORMATION = "AES/GCM/NoPadding"
    private const val TAG_BITS = 128
    private const val FORMAT = "v1"

    private val worker: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "meetifyy-vault").apply { isDaemon = true }
    }

    @Volatile
    private var preloaded: Future<Map<String, String?>>? = null

    /** Touched only on [worker]. */
    private var key: SecretKey? = null

    /** Starts reading both slots in the background (idempotent). */
    fun preload(context: Context) {
        if (preloaded != null) return
        synchronized(this) {
            if (preloaded != null) return
            val app = context.applicationContext
            preloaded = worker.submit<Map<String, String?>> {
                // First launch after the update from the Capacitor app: carry
                // its sign-in over (once), before the launch read sees the slot.
                LegacySessionImporter.run(app, hasSession = prefs(app).contains(SESSION)) { value ->
                    check(prefs(app).edit().putString(SESSION, seal(SESSION, value)).commit()) {
                        "The imported session could not be written"
                    }
                }
                SLOTS.associateWith { readNow(app, it) }
            }
        }
    }

    /**
     * The values as read at start-up; waits for [preload] if it is still running.
     *
     * Used once: the next launch in this process (Dart started again while the
     * process lives: Back out and reopen, a recreated activity, a hot restart)
     * reads the vault afresh. Kept for the process, it handed every later launch
     * the session as it was when the process began, so a refresh token rotated
     * since was presented in its old form, the server took it for a replay and
     * revoked the session (seen in the dev API log, 2026-11-25, R-05).
     */
    fun launchValues(context: Context): Map<String, String?> {
        preload(context)
        val values = preloaded!!.get()
        synchronized(this) { preloaded = null }
        return values
    }

    fun read(context: Context, slot: String): String? =
        worker.submit<String?> { readNow(context.applicationContext, slot) }.get()

    fun write(context: Context, slot: String, value: String) {
        worker.submit {
            val prefs = prefs(context.applicationContext)
            val sealed = seal(slot, value)
            check(prefs.edit().putString(slot, sealed).commit()) { "The session could not be written" }
        }.get()
        forgetPreload()
    }

    fun delete(context: Context, slot: String) {
        worker.submit {
            check(prefs(context.applicationContext).edit().remove(slot).commit()) { "The session could not be removed" }
        }.get()
        forgetPreload()
    }

    /** A preload read before a write is stale once the write lands. */
    private fun forgetPreload() {
        synchronized(this) { preloaded = null }
    }

    private fun prefs(context: Context): SharedPreferences =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun readNow(context: Context, slot: String): String? {
        val prefs = prefs(context)
        val stored = prefs.getString(slot, null) ?: return null
        return try {
            open(slot, stored)
        } catch (_: Exception) {
            prefs.edit().remove(slot).commit()
            null
        }
    }

    private fun seal(slot: String, value: String): String {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, secretKey())
        cipher.updateAAD(slot.toByteArray(Charsets.UTF_8))
        val sealed = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
        return "$FORMAT:${encode(cipher.iv)}:${encode(sealed)}"
    }

    private fun open(slot: String, stored: String): String {
        val parts = stored.split(':')
        require(parts.size == 3 && parts[0] == FORMAT) { "Unknown vault format" }
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, secretKey(), GCMParameterSpec(TAG_BITS, decode(parts[1])))
        cipher.updateAAD(slot.toByteArray(Charsets.UTF_8))
        return String(cipher.doFinal(decode(parts[2])), Charsets.UTF_8)
    }

    private fun secretKey(): SecretKey {
        key?.let { return it }
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = keyStore.getKey(KEY_ALIAS, null) as? SecretKey
        val created = existing ?: KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(
                KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build(),
            )
            generateKey()
        }
        key = created
        return created
    }

    private fun encode(bytes: ByteArray) = Base64.encodeToString(bytes, Base64.NO_WRAP)

    private fun decode(text: String): ByteArray = Base64.decode(text, Base64.NO_WRAP)
}
