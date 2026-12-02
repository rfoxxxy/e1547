package cc.neonteam.e1547.core.privacy

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import java.io.File
import java.nio.ByteBuffer
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/** A single device-bound record commits the PIN verifier and biometric policy together. */
class EncryptedPrivacyStorage(private val path: File, private val alias: String) : PrivacyPolicyStorage {
    private val file = AtomicFile(path)
    private val aad = "cc.neonteam.e1547/privacy/v1".toByteArray(Charsets.UTF_8)
    @Synchronized override fun read(): PrivacyPolicy {
        if (!path.exists() && !File(path.path + ".bak").exists() && !File(path.path + ".new").exists()) return PrivacyPolicy()
        try {
            val bytes = file.readFully()
            // The policy holds fixed-size verifier metadata, never the raw PIN.
            if (bytes.size !in 30..4_096) throw PrivacyException(PrivacyError.STORAGE)
            val buffer = ByteBuffer.wrap(bytes)
            if (buffer.get().toInt() != 1) throw PrivacyException(PrivacyError.STORAGE)
            val nonce = ByteArray(12).also(buffer::get)
            val ciphertext = ByteArray(buffer.remaining()).also(buffer::get)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key(create = false), GCMParameterSpec(128, nonce)); cipher.updateAAD(aad)
            val plaintext = cipher.doFinal(ciphertext)
            return try { Json.decodeFromString<PrivacyPolicy>(plaintext.decodeToString()).also(PrivacyPolicy::validate) }
            finally { plaintext.fill(0) }
        } catch (failure: Exception) { throw PrivacyException(PrivacyError.STORAGE) }
    }
    @Synchronized override fun write(policy: PrivacyPolicy) {
        policy.validate()
        val parent = path.parentFile ?: throw PrivacyException(PrivacyError.STORAGE)
        if (!parent.isDirectory && !parent.mkdirs()) throw PrivacyException(PrivacyError.STORAGE)
        val plaintext = Json.encodeToString(policy).toByteArray(Charsets.UTF_8)
        val sealed = try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, key(create = true)); cipher.updateAAD(aad)
            val ciphertext = cipher.doFinal(plaintext)
            ByteBuffer.allocate(1 + cipher.iv.size + ciphertext.size).put(1).put(cipher.iv).put(ciphertext).array()
        } catch (failure: Exception) { throw PrivacyException(PrivacyError.STORAGE) }
        finally { plaintext.fill(0) }
        var stream: java.io.FileOutputStream? = null
        try {
            stream = file.startWrite(); stream.write(sealed); stream.fd.sync(); file.finishWrite(stream); stream = null
            // AtomicFile.finishWrite returns void, including on a failed rename.
            // Read-back must verify the exact committed policy before success.
            if (read() != policy) throw PrivacyException(PrivacyError.STORAGE)
        } catch (failure: Exception) {
            stream?.let(file::failWrite)
            throw PrivacyException(PrivacyError.STORAGE)
        }
    }
    private fun key(create: Boolean): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        if (!create) throw PrivacyException(PrivacyError.STORAGE)
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        }.generateKey()
    }
}
