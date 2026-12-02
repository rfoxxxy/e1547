package cc.neonteam.e1547.core.identity

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.nio.ByteBuffer
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.inject.Inject
import javax.inject.Singleton
import org.json.JSONObject

data class IdentitySecrets(val apiKey: String? = null, val cookie: String? = null, val headers: Map<String, String> = emptyMap()) {
    // Do not let default data-class logging reveal credentials.
    override fun toString(): String = "IdentitySecrets(redacted)"
}

/** Secrets are encrypted before entering Room, so row/credential updates are atomic. */
@Singleton
class SecretVault @Inject constructor() {
    private val alias = "e1547.identity.v1"
    @Synchronized
    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        }.generateKey()
    }
    fun seal(identityId: String, secrets: IdentitySecrets): ByteArray {
        val json = JSONObject().put("apiKey", secrets.apiKey).put("cookie", secrets.cookie).put("headers", JSONObject(secrets.headers))
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        cipher.updateAAD(identityId.toByteArray(Charsets.UTF_8))
        val encrypted = cipher.doFinal(json.toString().toByteArray(Charsets.UTF_8))
        return ByteBuffer.allocate(1 + cipher.iv.size + encrypted.size).put(cipher.iv.size.toByte()).put(cipher.iv).put(encrypted).array()
    }
    fun open(identityId: String, value: ByteArray): IdentitySecrets {
        val buffer = ByteBuffer.wrap(value)
        val ivSize = buffer.get().toInt() and 0xff
        require(ivSize == 12 && buffer.remaining() > ivSize)
        val iv = ByteArray(ivSize).also(buffer::get)
        val encrypted = ByteArray(buffer.remaining()).also(buffer::get)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, iv))
        cipher.updateAAD(identityId.toByteArray(Charsets.UTF_8))
        val json = JSONObject(String(cipher.doFinal(encrypted), Charsets.UTF_8))
        val headers = json.optJSONObject("headers") ?: JSONObject()
        return IdentitySecrets(
            apiKey = json.optString("apiKey").takeIf(String::isNotEmpty),
            cookie = json.optString("cookie").takeIf(String::isNotEmpty),
            headers = headers.keys().asSequence().associateWith(headers::getString),
        )
    }
}
