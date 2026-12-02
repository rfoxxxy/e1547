package cc.neonteam.e1547.core.privacy

import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.PBEKeySpec
import kotlinx.serialization.Serializable

@Serializable data class PinVerifier(val version: Int, val iterations: Int, val salt: String, val verifier: String) {
    fun valid(): Boolean = version == 1 && iterations == ITERATIONS && runCatching {
        Base64.getDecoder().decode(salt).size == 32 && Base64.getDecoder().decode(verifier).size == 32
    }.getOrDefault(false)
    fun verifies(pin: String): Boolean {
        if (!valid()) throw PrivacyException(PrivacyError.STORAGE)
        val salt = Base64.getDecoder().decode(salt)
        val expected = Base64.getDecoder().decode(verifier)
        val candidate = derive(pin, salt)
        return try { MessageDigest.isEqual(expected, candidate) } finally { candidate.fill(0); expected.fill(0); salt.fill(0) }
    }
    override fun toString() = "PinVerifier(redacted)"
    companion object {
        const val ITERATIONS = 600_000
        fun create(pin: String): PinVerifier {
            if (pin.isEmpty()) throw PrivacyException(PrivacyError.EMPTY_PIN)
            val salt = ByteArray(32).also(SecureRandom()::nextBytes)
            val derived = derive(pin, salt)
            return try { PinVerifier(1, ITERATIONS, Base64.getEncoder().encodeToString(salt), Base64.getEncoder().encodeToString(derived)) }
            finally { salt.fill(0); derived.fill(0) }
        }
        private fun derive(pin: String, salt: ByteArray): ByteArray {
            val characters = pin.toCharArray()
            val specification = PBEKeySpec(characters, salt, ITERATIONS, 256)
            return try { SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(specification).encoded }
            finally { specification.clearPassword(); characters.fill('\u0000') }
        }
    }
}

@Serializable data class PrivacyPolicy(val version: Int = 1, val pin: PinVerifier? = null, val biometricEnabled: Boolean = false) {
    val enabled: Boolean get() = pin != null || biometricEnabled
    fun validate() { if (version != 1 || pin?.valid() == false) throw PrivacyException(PrivacyError.STORAGE) }
    override fun toString() = "PrivacyPolicy(redacted)"
}

enum class PrivacyError { EMPTY_PIN, PIN_MISMATCH, INCORRECT_PIN, AUTHENTICATION, CANCELLED, UNAVAILABLE, STORAGE, PREFERENCES }
class PrivacyException(val reason: PrivacyError) : Exception(reason.name)

interface PrivacyPolicyStorage {
    /** Blocking storage operations are called only on the controller's IO dispatcher. */
    fun read(): PrivacyPolicy
    fun write(policy: PrivacyPolicy)
}
