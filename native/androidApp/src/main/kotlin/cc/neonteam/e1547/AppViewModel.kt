package cc.neonteam.e1547

import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import cc.neonteam.e1547.core.api.*
import cc.neonteam.e1547.core.identity.*
import cc.neonteam.e1547.core.logs.AppLog
import cc.neonteam.e1547.core.media.CacheService
import cc.neonteam.e1547.core.media.remoteMediaUrl
import cc.neonteam.e1547.core.storage.*
import dagger.hilt.android.lifecycle.HiltViewModel
import e1547.api.*
import javax.inject.Inject
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.launch

enum class AppError { NETWORK, AUTHENTICATION, FORBIDDEN, NOT_FOUND, RATE_LIMITED, VALIDATION, CHALLENGE, SERVER, STORAGE, INVALID_HOST, INVALID_HEADERS, MISSING_CREDENTIALS, DUPLICATE_IDENTITY, NO_COOKIES }
enum class ConnectionState { IDLE, LOADING, READY, FAILED }

data class IdentityDraft(
    val id: String? = null,
    val host: String = "https://e926.net",
    val guest: Boolean = true,
    val username: String = "",
    val apiKey: String = "",
    val hasSavedKey: Boolean = false,
    val headers: String = "",
    val saving: Boolean = false,
    val error: AppError? = null,
) {
    override fun toString() = "IdentityDraft(redacted)"
}
data class ChallengeTarget(val identityId: String?, val host: String, val cookie: String?, val draft: Boolean, val userAgent: String = APP_USER_AGENT) {
    override fun toString() = "ChallengeTarget(redacted)"
}
data class AppState(
    val loading: Boolean = true,
    val settings: GlobalSettings = GlobalSettings(),
    val identities: List<IdentitySummary> = emptyList(),
    val active: IdentitySummary? = null,
    val connection: ConnectionState = ConnectionState.IDLE,
    val error: AppError? = null,
    val profile: AccountProfile? = null,
    val avatarUrl: String? = null,
    val editor: IdentityDraft? = null,
    val challenge: ChallengeTarget? = null,
)

@HiltViewModel
class AppViewModel @Inject constructor(
    private val identities: IdentityRepository,
    private val preferences: GlobalPreferences,
    val sessions: ApiSessionProvider,
    private val cache: CacheService,
    private val savedState: SavedStateHandle,
    private val follows: cc.neonteam.e1547.feature.follows.FollowSync,
    val backup: cc.neonteam.e1547.feature.settings.BackupService,
) : ViewModel() {
    private val mutable = MutableStateFlow(AppState())
    val state = mutable.asStateFlow()
    val pendingLink = preferences.settings.map { it.pendingLink }.distinctUntilChanged()
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)
    val pendingNotification = preferences.settings.map { it.pendingNotification }.distinctUntilChanged()
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)
    val cacheState = cache.state
    fun recoverRestore() { viewModelScope.launch { backup.recover() } }
    fun upvoteFavorites(value: Boolean) { viewModelScope.launch { preferences.upvoteFavorites(value) } }
    fun swipeToClose(value: Boolean) { viewModelScope.launch { preferences.swipeToClose(value) } }
    fun measureCache() { viewModelScope.launch { cache.measure() } }
    fun clearCache() { viewModelScope.launch { cache.clear() } }
    val onboardingStep = savedState.getStateFlow("onboarding_step", 0)
    private val sessionRetry = MutableStateFlow(0L)
    private var refreshJob: Job? = null
    private var editorJob: Job? = null
    private var editorSecrets = IdentitySecrets()

    init {
        viewModelScope.launch {
            flow {
                backup.recover()
                identities.initialize()
                emitAll(combine(preferences.settings, identities.identities) { settings, all -> settings to all })
            }.retryWhen { error, _ ->
                if (error is CancellationException) throw error
                mutable.update { it.copy(loading = false, error = AppError.STORAGE) }
                delay(1_000)
                true
            }.collect { (settings, all) ->
                AppLog.setVerbose(settings.verboseLogs)
                // Snapshot delivery must never wait for Keystore or the network.
                val active = all.firstOrNull { it.id == settings.activeIdentity }
                val changed = mutable.value.active != active
                if (changed) sessions.invalidate()
                mutable.update { it.copy(loading = false, settings = settings, identities = all, active = active,
                    profile = if (changed) null else it.profile, avatarUrl = if (changed) null else it.avatarUrl,
                    connection = if (changed) (if (active == null) ConnectionState.IDLE else ConnectionState.LOADING) else it.connection,
                    error = if (changed) null else it.error) }
            }
        }
        viewModelScope.launch {
            combine(state.map { it.active }.distinctUntilChanged(), sessionRetry, backup.state.map { it.blocked }.distinctUntilChanged()) { active, _, blocked -> active to blocked }
                .collectLatest { (active, blocked) ->
                    if (blocked) { refreshJob?.cancel(); sessions.invalidate(); return@collectLatest }
                    if (active == null || sessions.session.value?.identity != active) {
                        refreshJob?.cancel()
                        sessions.invalidate()
                        mutable.update { it.copy(connection = if (active == null) ConnectionState.IDLE else ConnectionState.LOADING,
                            profile = null, avatarUrl = null, error = null) }
                        if (active != null) try {
                            val credentials = identities.secrets(active.id)
                            if (backup.state.value.blocked || mutable.value.active != active || !identities.isCurrent(active)) return@collectLatest
                            kotlinx.coroutines.currentCoroutineContext().ensureActive()
                            if (backup.state.value.blocked || mutable.value.active != active) return@collectLatest
                            val session = sessions.replace(active, credentials)
                            if (!active.isGuest && credentials.apiKey.isNullOrBlank()) {
                                mutable.update { it.copy(connection = ConnectionState.FAILED, error = AppError.MISSING_CREDENTIALS) }
                            } else {
                                refresh(session)
                                follows.restart(active.id)
                            }
                        } catch (error: Exception) {
                            if (error is CancellationException) throw error
                            mutable.update { if (it.active == active) it.copy(connection = ConnectionState.FAILED, error = AppError.STORAGE) else it }
                        }
                    }
                }
        }
        viewModelScope.launch {
            state.map { it.active?.id }.distinctUntilChanged().collectLatest { id ->
                if (id != null) identities.profile(id).retryWhen { error, _ ->
                    if (error is CancellationException) throw error
                    AppLog.failure("profile_observe", "STORAGE")
                    delay(1_000)
                    true
                }.collect { profile ->
                    mutable.update { if (it.active?.id == id) it.copy(profile = profile) else it }
                }
            }
        }
    }

    fun step(value: Int) { savedState["onboarding_step"] = value.coerceIn(0, 2) }
    fun completeOnboarding() = launchStorage { preferences.finishOnboarding() }
    fun muteVideos(value: Boolean) = launchStorage { preferences.muted(value) }
    fun videoQuality(pixels: Long) = launchStorage { preferences.videoQuality(pixels) }
    fun theme(mode: ThemeMode) = launchStorage { preferences.theme(mode) }
    fun retainLink(url: String?) {
        if (url != null && android.net.Uri.parse(url).scheme in setOf("https", "http")) launchStorage { preferences.retainLink(url) }
    }
    fun retainNotification(value: String?) {
        if (value != null && runCatching { kotlinx.serialization.json.Json.decodeFromString<cc.neonteam.e1547.core.links.NotificationRoute>(value) }.isSuccess)
            launchStorage { preferences.retainNotification(value) }
    }
    fun consumeNotification(value: String) = launchStorage { preferences.consumeNotification(value) }
    fun consumeLink(url: String) = launchStorage { preferences.consumeLink(url) }

    fun switchIdentity(id: String) {
        if (id == state.value.active?.id) return
        refreshJob?.cancel()
        sessions.invalidate()
        mutable.update { it.copy(profile = null, avatarUrl = null, challenge = null, error = null) }
        launchStorage { identities.activate(id) }
    }
    fun removeIdentity(id: String) {
        follows.cancel(id)
        if (id == state.value.active?.id) {
            refreshJob?.cancel()
            sessions.invalidate()
            mutable.update { it.copy(profile = null, avatarUrl = null, challenge = null) }
        }
        launchStorage { identities.remove(id) }
    }

    fun retry() {
        val session = sessions.session.value
        if (session != null) refresh(session) else sessionRetry.update { it + 1 }
    }
    private fun refresh(session: NativeSession) {
        refreshJob?.cancel()
        refreshJob = viewModelScope.launch {
            val preferenceVersion = identities.preferenceVersion(session.identity.id)
            mutable.update { it.copy(connection = ConnectionState.LOADING, error = null) }
            val status = session.client.awaitStatus()
            if (!sessions.isCurrent(session)) return@launch
            var failure = status.error
            if (failure == null && !session.identity.isGuest) {
                val response = session.client.awaitAccount(session.identity.username)
                if (!sessions.isCurrent(session)) return@launch
                failure = response.error
                response.account?.let {
                    try { identities.saveProfile(session.identity.id, it, session.identity.revision, preferenceVersion) }
                    catch (error: Exception) {
                        if (error is CancellationException) throw error
                        AppLog.failure("profile_store", "STORAGE")
                    }
                    val avatar = it.avatarId?.let { avatarId -> session.client.awaitPost(avatarId).post }
                    if (!sessions.isCurrent(session)) return@launch
                    val reference = avatar?.fileUrl ?: avatar?.previewUrl
                    val avatarUrl = if (it.hasCroppedAvatar && reference != null && "/data/" in reference) {
                        reference.substringBefore("/data/") + "/data/avatars/${it.id}.jpg?t=${it.avatarId}"
                    } else avatar?.previewUrl ?: avatar?.fileUrl
                    mutable.update { state -> state.copy(avatarUrl = remoteMediaUrl(avatarUrl)) }
                }
            }
            if (!sessions.isCurrent(session)) return@launch
            failure?.let { AppLog.failure("availability", it.kind.name, it.statusCode) }
            mutable.update { it.copy(connection = if (failure == null) ConnectionState.READY else ConnectionState.FAILED,
                error = failure?.toAppError()) }
            // No WebView is ever launched by a background/read failure. User explicitly opens it.
            if (failure?.kind == ApiErrorKind.CHALLENGE) {
                try { identities.replaceCookies(session.identity.id, null) }
                catch (error: Exception) { if (error is CancellationException) throw error; AppLog.failure("cookie_cleanup", "STORAGE") }
            }
        }
    }

    fun addSignIn() { val host = state.value.active?.host ?: "https://e926.net"; editIdentity(); updateEditor { it.copy(guest = false, host = host) } }
    fun editIdentity(identity: IdentitySummary? = null) {
        editorJob?.cancel()
        editorSecrets = IdentitySecrets()
        mutable.update { it.copy(editor = IdentityDraft(id = identity?.id, host = identity?.host ?: "https://e926.net",
            guest = identity?.isGuest ?: true, username = identity?.username ?: "")) }
        if (identity != null) editorJob = viewModelScope.launch {
            try {
                editorSecrets = identities.secrets(identity.id)
                mutable.update { current -> current.copy(editor = current.editor?.takeIf { it.id == identity.id }?.copy(
                    hasSavedKey = editorSecrets.apiKey != null,
                    headers = editorSecrets.headers.entries.joinToString("\n") { "${it.key}: ${it.value}" },
                )) }
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                mutable.update { it.copy(editor = it.editor?.copy(error = AppError.STORAGE)) }
            }
        }
    }
    fun updateEditor(change: (IdentityDraft) -> IdentityDraft) {
        mutable.update { it.copy(editor = it.editor?.let(change)?.copy(error = null)) }
    }
    fun closeEditor() {
        editorJob?.cancel()
        editorSecrets = IdentitySecrets()
        mutable.update { it.copy(editor = null, challenge = null) }
    }
    fun submitEditor() {
        val draft = state.value.editor ?: return
        if (draft.saving) return
        val host = try { IdentityValidation.normalizeHost(draft.host) } catch (_: Exception) { editorError(AppError.INVALID_HOST); return }
        val headers = try { IdentityValidation.headers(draft.headers) } catch (_: Exception) { editorError(AppError.INVALID_HEADERS); return }
        val username = if (draft.guest) "" else draft.username.trim()
        val key = if (draft.guest) null else draft.apiKey.trim().ifEmpty { editorSecrets.apiKey.orEmpty() }
        if (!draft.guest && (username.isEmpty() || key.isNullOrEmpty())) { editorError(AppError.MISSING_CREDENTIALS); return }
        val duplicate = state.value.identities.firstOrNull { it.id != draft.id && it.host == host && it.username.equals(username, ignoreCase = true) }
        if (duplicate != null) {
            // Guest selection is idempotent, matching the reference's existing-guest reuse.
            if (draft.id == null && draft.guest) {
                mutable.update { it.copy(editor = draft.copy(saving = true)) }
                editorJob = viewModelScope.launch {
                    try {
                        if (state.value.active?.id != duplicate.id) {
                            refreshJob?.cancel()
                            sessions.invalidate()
                            identities.activate(duplicate.id)
                        }
                        if (!state.value.settings.onboarded) preferences.finishOnboarding()
                        editorSecrets = IdentitySecrets()
                        mutable.update { it.copy(editor = null) }
                    } catch (error: Exception) {
                        if (error is CancellationException) throw error
                        editorError(AppError.STORAGE)
                    }
                }
            } else editorError(AppError.DUPLICATE_IDENTITY)
            return
        }
        val secrets = editorSecrets.copy(apiKey = key, headers = headers)
        editorSecrets = secrets
        mutable.update { it.copy(editor = draft.copy(host = host, saving = true, error = null)) }
        editorJob = viewModelScope.launch {
            val client = ApiClient(ApiSessionProvider.config(host, username, secrets))
            try {
                var failure = client.awaitStatus().error
                var account: ApiAccount? = null
                if (failure == null && !draft.guest) {
                    val response = client.awaitAccount(username)
                    failure = response.error
                    account = response.account
                }
                if (failure != null) {
                    AppLog.failure("identity_verify", failure.kind.name, failure.statusCode)
                    editorError(failure.toAppError())
                    if (failure.kind == ApiErrorKind.CHALLENGE) {
                        val cleanHeaders = editorSecrets.headers.mapValues { (name, value) ->
                            if (name.equals("cookie", true)) IdentityValidation.withoutCloudflareCookies(value) else value
                        }.filterValues(String::isNotEmpty)
                        editorSecrets = editorSecrets.copy(cookie = null, headers = cleanHeaders)
                        mutable.update { it.copy(editor = it.editor?.copy(headers = cleanHeaders.entries.joinToString("\n") { entry -> "${entry.key}: ${entry.value}" })) }
                    }
                    return@launch
                }
                identities.save(draft.id, host, username, secrets, account)
                if (!state.value.settings.onboarded) preferences.finishOnboarding()
                editorSecrets = IdentitySecrets()
                mutable.update { it.copy(editor = null) }
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                editorError(AppError.STORAGE)
            } finally { client.close() }
        }
    }
    private fun editorError(error: AppError) { mutable.update { it.copy(editor = it.editor?.copy(saving = false, error = error)) } }

    fun openChallenge(forDraft: Boolean = false) {
        if (forDraft) {
            val draft = state.value.editor ?: return
            val config = ApiSessionProvider.config(draft.host, draft.username, editorSecrets)
            mutable.update { it.copy(challenge = ChallengeTarget(draft.id, draft.host, editorSecrets.cookie, true, config.userAgent)) }
        } else {
            val active = state.value.active ?: return
            launchStorage {
                val secrets = identities.secrets(active.id)
                if (state.value.active?.id == active.id) {
                    val config = ApiSessionProvider.config(active.host, active.username, secrets)
                    mutable.update { it.copy(challenge = ChallengeTarget(active.id, active.host, secrets.cookie, false, config.userAgent)) }
                }
            }
        }
    }
    fun closeChallenge() { mutable.update { it.copy(challenge = null) } }
    fun completeChallenge(target: ChallengeTarget, rawCookie: String?) {
        if (state.value.challenge != target) return
        val cookies = IdentityValidation.cloudflareCookies(rawCookie)
        if (cookies == null) {
            mutable.update { it.copy(challenge = null, error = if (target.draft) it.error else AppError.NO_COOKIES) }
            if (target.draft) editorError(AppError.NO_COOKIES)
            return
        }
        mutable.update { it.copy(challenge = null) }
        if (target.draft) {
            editorSecrets = editorSecrets.copy(cookie = cookies)
            submitEditor()
        } else if (state.value.active?.id == target.identityId) {
            launchStorage { identities.replaceCookies(requireNotNull(target.identityId), cookies) }
        }
    }
    private fun launchStorage(block: suspend () -> Unit) = viewModelScope.launch {
        try { block() } catch (error: Exception) {
            if (error is CancellationException) throw error
            AppLog.failure("storage", "STORAGE")
            mutable.update { it.copy(error = AppError.STORAGE) }
        }
    }
    override fun onCleared() { refreshJob?.cancel(); editorJob?.cancel() }
}

fun ApiFailure.toAppError(): AppError = when (kind) {
    ApiErrorKind.AUTHENTICATION -> AppError.AUTHENTICATION
    ApiErrorKind.FORBIDDEN -> AppError.FORBIDDEN
    ApiErrorKind.NOT_FOUND -> AppError.NOT_FOUND
    ApiErrorKind.RATE_LIMITED -> AppError.RATE_LIMITED
    ApiErrorKind.VALIDATION -> AppError.VALIDATION
    ApiErrorKind.CHALLENGE -> AppError.CHALLENGE
    ApiErrorKind.TRANSPORT, ApiErrorKind.CANCELLED, ApiErrorKind.CLOSED -> AppError.NETWORK
    else -> AppError.SERVER
}
