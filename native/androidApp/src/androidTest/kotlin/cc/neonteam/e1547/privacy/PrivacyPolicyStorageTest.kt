package cc.neonteam.e1547.privacy

import android.content.Context
import android.util.AtomicFile
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import cc.neonteam.e1547.core.privacy.*
import java.io.File
import java.security.KeyStore
import java.util.UUID
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class PrivacyPolicyStorageTest {
    @Test fun encryptedPolicyReopensAndInterruptedWritePreservesOldVerifierAndBiometricFlag() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val directory = File(context.cacheDir, "privacy-test-${UUID.randomUUID()}")
        val path = File(directory, "policy.bin")
        val alias = "e1547.test.privacy.${UUID.randomUUID()}"
        try {
            val storage = EncryptedPrivacyStorage(path, alias)
            assertFalse(storage.read().enabled)
            val policy = PrivacyPolicy(pin = PinVerifier.create("DoNotPersistThisPIN"), biometricEnabled = true)
            storage.write(policy)
            assertFalse(path.readBytes().decodeToString().contains("DoNotPersistThisPIN"))
            assertEquals(policy, EncryptedPrivacyStorage(path, alias).read())
            AtomicFile(path).startWrite().use { it.write("incomplete replacement".toByteArray()) }
            assertEquals(policy, EncryptedPrivacyStorage(path, alias).read())
            storage.write(policy.copy(pin = null))
            val reopened = EncryptedPrivacyStorage(path, alias).read()
            assertNull(reopened.pin); assertTrue(reopened.biometricEnabled)
        } finally { directory.deleteRecursively(); KeyStore.getInstance("AndroidKeyStore").apply { load(null); deleteEntry(alias) } }
    }

    @Test fun corruptPolicyAndMissingDeviceKeyFailClosedWithoutGeneratingReplacementKey() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val directory = File(context.cacheDir, "privacy-test-${UUID.randomUUID()}")
        val path = File(directory, "policy.bin")
        val alias = "e1547.test.privacy.${UUID.randomUUID()}"
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        try {
            val storage = EncryptedPrivacyStorage(path, alias)
            storage.write(PrivacyPolicy(biometricEnabled = true))
            val encrypted = path.readBytes()
            path.writeText("corrupt")
            try { storage.read(); fail("Corrupt policy became unlocked") } catch (error: PrivacyException) { assertEquals(PrivacyError.STORAGE, error.reason) }
            assertEquals("corrupt", path.readText())
            path.writeBytes(encrypted); keyStore.deleteEntry(alias)
            try { storage.read(); fail("Missing device key became unlocked") } catch (error: PrivacyException) { assertEquals(PrivacyError.STORAGE, error.reason) }
            assertFalse(keyStore.containsAlias(alias))
        } finally { directory.deleteRecursively(); keyStore.deleteEntry(alias) }
    }
}
