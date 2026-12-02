package cc.neonteam.e1547.core.identity

import cc.neonteam.e1547.core.storage.*
import e1547.api.ApiAccount
import java.util.UUID
import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

@Singleton
class IdentityRepository @Inject constructor(
    private val dao: IdentityDao,
    private val vault: SecretVault,
    private val globals: GlobalPreferences,
) {
    private val mutation = Mutex()
    private val preferenceVersions = mutableMapOf<String, Long>()
    val identities = dao.observeIdentities()
    fun preferences(id: String) = dao.observePreferences(id)
    fun profile(id: String) = dao.observeProfile(id)
    suspend fun preferenceVersion(id: String): Long = mutation.withLock { preferenceVersions[id] ?: 0 }
    suspend fun currentPreferences(id: String): AccountPreferences? = dao.preferences(id)

    suspend fun blacklist(id: String, value: String, expectedCurrent: String? = null, local: Boolean = true, expectedRevision: Long? = null): Boolean = mutation.withLock {
        if (expectedRevision != null && dao.identity(id)?.revision != expectedRevision) return@withLock false
        val current = dao.preferences(id) ?: return@withLock false
        if (expectedCurrent != null && current.blacklist != expectedCurrent) return@withLock false
        dao.updatePreferences(current.copy(blacklist = value, blacklistLocal = local))
        preferenceVersions[id] = (preferenceVersions[id] ?: 0) + 1
        true
    }

    suspend fun initialize() = mutation.withLock {
        val all = dao.summaries().ifEmpty {
            val id = addRecord("https://e926.net", "", IdentitySecrets())
            listOf(IdentitySummary(id, "https://e926.net", "", 0))
        }
        if (all.none { it.id == globals.settings.first().activeIdentity }) globals.activate(all.first().id)
    }

    suspend fun isCurrent(identity: IdentitySummary): Boolean = dao.matches(identity.id, identity.host, identity.username, identity.revision) == 1
    suspend fun secrets(id: String): IdentitySecrets = withContext(Dispatchers.IO) {
        val record = requireNotNull(dao.identity(id))
        vault.open(id, record.encryptedSecrets)
    }

    suspend fun save(id: String?, host: String, username: String, secrets: IdentitySecrets, account: ApiAccount? = null): String = mutation.withLock {
        if (id == null) {
            addRecord(host, username, secrets, account).also { globals.activate(it) }
        } else {
            val record = requireNotNull(dao.identity(id))
            require(record.host == host) // A host change is a new identity, never a credential transfer.
            val encrypted = withContext(Dispatchers.IO) { vault.seal(id, secrets) }
            val current = requireNotNull(dao.preferences(id))
            val changesUser = record.username != username
            val preferences = current.copy(blacklist = if (current.blacklistLocal && !changesUser) current.blacklist else account?.blacklistedTags ?: current.blacklist,
                perPage = if (current.pageSizeLocal && !changesUser) current.perPage else account?.perPage ?: current.perPage,
                blacklistLocal = current.blacklistLocal && !changesUser, pageSizeLocal = current.pageSizeLocal && !changesUser)
            dao.saveEdited(record.copy(username = username, encryptedSecrets = encrypted, revision = record.revision + 1),
                preferences, account?.profile(id), clearOldProfile = record.username != username)
            id
        }
    }

    suspend fun historySettings(id: String, write: Boolean, trim: Boolean) = mutation.withLock {
        val current = dao.preferences(id) ?: return@withLock
        dao.updatePreferences(current.copy(writeHistory = write, trimHistory = trim))
    }

    suspend fun pageSize(id: String, value: Int) = mutation.withLock {
        require(value > 0)
        val current = dao.preferences(id) ?: return@withLock
        dao.updatePreferences(current.copy(perPage = value, pageSizeLocal = true))
    }

    suspend fun homeTags(id: String, value: String) = mutation.withLock {
        val current = dao.preferences(id) ?: return@withLock
        dao.updatePreferences(current.copy(homeTags = value))
    }

    suspend fun activate(id: String) = mutation.withLock {
        requireNotNull(dao.identity(id))
        globals.activate(id)
    }

    suspend fun remove(id: String) = mutation.withLock {
        val all = dao.summaries()
        if (all.none { it.id == id }) return@withLock
        if (globals.settings.first().activeIdentity == id) {
            // If it is the last identity, create the replacement after deletion to preserve uniqueness.
            val next = all.firstOrNull { it.id != id }
            if (next != null) globals.activate(next.id)
        }
        dao.deleteIdentity(id) // SQLite foreign keys cascade preferences and profile.
        val remaining = dao.summaries()
        if (remaining.isEmpty()) globals.activate(addRecord("https://e926.net", "", IdentitySecrets()))
    }

    suspend fun replaceCookies(id: String, cookies: String?) = mutation.withLock {
        val record = dao.identity(id) ?: return@withLock
        withContext(Dispatchers.IO) {
            val current = vault.open(id, record.encryptedSecrets)
            val clean = IdentityValidation.cloudflareCookies(cookies)
            val headers = current.headers.mapValues { (key, value) ->
                if (key.equals("cookie", true)) IdentityValidation.withoutCloudflareCookies(value) else value
            }.filterValues(String::isNotEmpty)
            if (current.cookie != clean || current.headers != headers) dao.updateIdentity(record.copy(
                encryptedSecrets = vault.seal(id, current.copy(cookie = clean, headers = headers)), revision = record.revision + 1,
            ))
        }
    }

    suspend fun saveProfile(id: String, account: ApiAccount, expectedRevision: Long, expectedPreferenceVersion: Long? = null) = mutation.withLock {
        val mayUpdateBlacklist = expectedPreferenceVersion == null || expectedPreferenceVersion == (preferenceVersions[id] ?: 0)
        dao.saveProfile(account.profile(id), account.blacklistedTags.takeIf { mayUpdateBlacklist }, account.perPage, expectedRevision)
    }
    private fun ApiAccount.profile(id: String) = AccountProfile(id, this.id, name, avatarId, hasCroppedAvatar, level, levelString)

    private suspend fun addRecord(host: String, username: String, secrets: IdentitySecrets, account: ApiAccount? = null): String {
        val id = UUID.randomUUID().toString()
        val known = host == "https://e621.net" || host == "https://e926.net"
        val encrypted = withContext(Dispatchers.IO) { vault.seal(id, secrets) }
        dao.create(IdentityRecord(id, host, username, encrypted), AccountPreferences(id,
            homeTags = if (known) "score:>=20" else "",
            blacklist = account?.blacklistedTags ?: if (known) "young -rating:s\ngore\nscat\nwatersports" else "",
            perPage = account?.perPage ?: 80,
        ), account?.profile(id))
        return id
    }
}
