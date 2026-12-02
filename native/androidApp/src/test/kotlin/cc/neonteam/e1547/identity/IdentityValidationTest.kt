package cc.neonteam.e1547.identity

import cc.neonteam.e1547.core.identity.IdentityValidation
import org.junit.Assert.*
import org.junit.Test

class IdentityValidationTest {
    @Test fun originsAreNormalizedWithoutAcceptingCredentialOrPathInjection() {
        assertEquals("https://e926.net", IdentityValidation.normalizeHost("  E926.NET/ "))
        assertEquals("https://example.com:8443", IdentityValidation.normalizeHost("https://example.com:8443"))
        assertEquals("http://example.com/booru", IdentityValidation.normalizeHost("http://example.com/booru/"))
        listOf("file://example.com", "https://user:secret@example.com", "https://example.com?api_key=x", "https://example.com#x").forEach {
            assertTrue(it, runCatching { IdentityValidation.normalizeHost(it) }.isFailure)
        }
    }
    @Test fun customHeadersPreserveCredentialsButRejectTransportOwnedFieldsAndInjection() {
        assertEquals(mapOf("authorization" to "Custom value", "user-agent" to "Browser UA", "cookie" to "site=1"),
            IdentityValidation.headers("Authorization: Custom value\nUser-Agent: Browser UA\nCookie: site=1"))
        listOf("Host: attacker.invalid", "Content-Length: 1", "X-Test: a\rmalformed", "Invalid name: a", "X-Test: a\nx-test: b").forEach {
            assertTrue(it, runCatching { IdentityValidation.headers(it) }.isFailure)
        }
    }
    @Test fun cloudflareCaptureAndCleanupKeepUnrelatedCookieStateSeparate() {
        val raw = "site=keep; cf_clearance=clear; __cf_bm=bot; cf_chl_2=transient; account=also_keep"
        assertEquals("cf_clearance=clear; __cf_bm=bot", IdentityValidation.cloudflareCookies(raw))
        assertEquals("site=keep; account=also_keep", IdentityValidation.withoutCloudflareCookies(raw))
        assertNull(IdentityValidation.cloudflareCookies("site=keep"))
    }
}
