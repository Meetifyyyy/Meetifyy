package app.meetifyy

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.SecureRandom
import java.security.Signature
import java.security.spec.ECGenParameterSpec

/**
 * This phone's identity towards the API: a P-256 key made inside the Android
 * Keystore, which signs with it but never gives it out. The server ties the
 * session to it, so a copied refresh token works on no other device
 * (backend/src/auth/session/device-proof.ts has the format and the rules).
 *
 * No user authentication, so a renewal can run while the screen is locked.
 * The key is never deleted on a failure: a busy Keystore recovers, and a new
 * key would sign the user out.
 */
object DeviceKey {
    private const val ALIAS = "meetifyy.device.v1"
    private const val STORE = "AndroidKeyStore"

    /** `v1.<public key>.<nonce>.<signature>` over [subject]. */
    @Synchronized
    fun prove(subject: String): String = try {
        sign(subject)
    } catch (_: Exception) {
        // The Keystore is a service and can fail once under load.
        sign(subject)
    }

    private fun sign(subject: String): String {
        val entry = entry() ?: create()
        val nonce = encode(ByteArray(16).also { SecureRandom().nextBytes(it) })
        val signature = Signature.getInstance("SHA256withECDSA").run {
            initSign(entry.privateKey)
            update("meetifyy.device-proof.v1\n$nonce\n$subject".toByteArray(Charsets.UTF_8))
            sign()
        }
        return "v1.${encode(entry.certificate.publicKey.encoded)}.$nonce.${encode(signature)}"
    }

    private fun entry(): KeyStore.PrivateKeyEntry? =
        KeyStore.getInstance(STORE).apply { load(null) }.getEntry(ALIAS, null) as? KeyStore.PrivateKeyEntry

    private fun create(): KeyStore.PrivateKeyEntry {
        KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, STORE).run {
            initialize(
                KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_SIGN)
                    .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                    .setDigests(KeyProperties.DIGEST_SHA256)
                    .build(),
            )
            generateKeyPair()
        }
        return checkNotNull(entry()) { "The device key could not be created" }
    }

    private fun encode(bytes: ByteArray) =
        Base64.encodeToString(bytes, Base64.URL_SAFE or Base64.NO_PADDING or Base64.NO_WRAP)
}
