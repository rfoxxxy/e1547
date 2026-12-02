package cc.neonteam.e1547

import cc.neonteam.e1547.core.links.openExternalBrowser
import cc.neonteam.e1547.feature.community.*
import kotlinx.serialization.json.Json
import kotlinx.serialization.encodeToString
import cc.neonteam.e1547.core.network.*
import androidx.activity.ComponentActivity
import androidx.activity.compose.LocalActivity
import androidx.activity.SystemBarStyle
import androidx.activity.enableEdgeToEdge
import androidx.compose.animation.Crossfade
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.ui.unit.IntOffset
import cc.neonteam.e1547.core.storage.ThemeMode
import android.net.Uri
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.layout.ContentScale
import coil3.compose.AsyncImage
import coil3.request.ImageRequest
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.navigation3.runtime.rememberDecoratedNavEntries
import androidx.navigation3.runtime.rememberSaveableStateHolderNavEntryDecorator
import androidx.lifecycle.viewmodel.navigation3.rememberViewModelStoreNavEntryDecorator
import cc.neonteam.e1547.feature.posts.PostsScreen
import cc.neonteam.e1547.feature.posts.PostDetailScreen
import cc.neonteam.e1547.feature.posts.PostEditorScreen
import cc.neonteam.e1547.feature.posts.PostGalleryTarget
import cc.neonteam.e1547.feature.pools.PoolScreen
import cc.neonteam.e1547.feature.pools.PoolReaderLocation
import cc.neonteam.e1547.feature.pools.PoolReaderScreen
import cc.neonteam.e1547.core.links.LinkParser
import cc.neonteam.e1547.core.logs.AppLog
import cc.neonteam.e1547.core.logs.DiagnosticLevel
import kotlinx.serialization.json.JsonPrimitive
import cc.neonteam.e1547.core.api.NativeSession
import cc.neonteam.e1547.core.media.imageRequest
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.navigation3.runtime.entryProvider
import androidx.navigation3.runtime.rememberNavBackStack
import androidx.navigation3.ui.NavDisplay
import cc.neonteam.e1547.feature.identity.*
import cc.neonteam.e1547.feature.settings.CacheSetting
import cc.neonteam.e1547.feature.settings.VideoSettings
import cc.neonteam.e1547.feature.onboarding.*
import cc.neonteam.e1547.probe.MediaProbeScreen
import cc.neonteam.e1547.theme.E1547Theme
import cc.neonteam.e1547.ui.navigation.*

internal fun poolLinkRoute(link: cc.neonteam.e1547.core.links.NativeLink): Route =
    Route(Destination.POOLS, link.numericId?.toString() ?: link.query?.let { Json.encodeToString(it) })

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun App(viewModel: AppViewModel, privacy: cc.neonteam.e1547.core.privacy.PrivacyController) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val backup by viewModel.backup.state.collectAsStateWithLifecycle()
    val step by viewModel.onboardingStep.collectAsStateWithLifecycle()
    val activity = LocalActivity.current as? ComponentActivity
    val dark = when (state.settings.theme) { ThemeMode.SYSTEM -> isSystemInDarkTheme(); ThemeMode.DARK, ThemeMode.AMOLED, ThemeMode.BLUE -> true; ThemeMode.LIGHT -> false }
    SideEffect {
        val bars = if (dark) SystemBarStyle.dark(android.graphics.Color.TRANSPARENT) else SystemBarStyle.light(android.graphics.Color.TRANSPARENT, android.graphics.Color.TRANSPARENT)
        activity?.enableEdgeToEdge(statusBarStyle = bars, navigationBarStyle = bars)
    }
    E1547Theme(state.settings.theme) {
        cc.neonteam.e1547.feature.privacy.PrivacyHost(privacy) {
        val privacyState by privacy.state.collectAsStateWithLifecycle()
        val lifecycle = androidx.lifecycle.compose.LocalLifecycleOwner.current.lifecycle
        val lifecycleState by lifecycle.currentStateFlow.collectAsStateWithLifecycle(minActiveState = androidx.lifecycle.Lifecycle.State.CREATED)
        val resumed = lifecycleState.isAtLeast(androidx.lifecycle.Lifecycle.State.RESUMED)
        val unobstructed = state.editor == null && state.challenge == null
        fun canPresent() = privacy.unlocked && !viewModel.backup.state.value.blocked && lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.RESUMED) &&
            viewModel.state.value.editor == null && viewModel.state.value.challenge == null
        CompositionLocalProvider(LocalPresentationGate provides PresentationGate(resumed && unobstructed && !privacyState.locked && !privacyState.loading && !backup.blocked, ::canPresent)) {
        cc.neonteam.e1547.feature.tasks.TaskFolderHost(enabled = resumed && unobstructed && privacy.unlocked && !privacyState.loading && !backup.blocked, canPresent = ::canPresent)
        Crossfade(targetState = if (state.loading) 0 else if (!state.settings.onboarded) 1 else 2,
            animationSpec = MaterialTheme.motionScheme.defaultEffectsSpec(), label = "app_launch") { phase ->
            when (phase) {
                0 -> Surface(Modifier.fillMaxSize()) { Box(contentAlignment = Alignment.Center) { CircularProgressIndicator() } }
                1 -> OnboardingScreen(step, state.settings.theme, viewModel::step, viewModel::theme,
                    { viewModel.completeOnboarding() }, viewModel::addSignIn)
                else -> key(state.active?.id, state.active?.username) { AppShell(state, viewModel, privacy) }
            }
        }
        state.editor?.let { IdentityEditor(it, viewModel::updateEditor, viewModel::submitEditor, viewModel::closeEditor, { viewModel.openChallenge(true) }) }
        state.challenge?.let { target -> ChallengeScreen(target, viewModel::closeChallenge) { viewModel.completeChallenge(target, it) } }
        cc.neonteam.e1547.feature.settings.BackupMaintenance(backup, viewModel::recoverRestore)
        }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun AppShell(state: AppState, model: AppViewModel, privacy: cc.neonteam.e1547.core.privacy.PrivacyController) {
    val browse = rememberNavBackStack(Route(Destination.BROWSE))
    val follows = rememberNavBackStack(Route(Destination.FOLLOWS))
    val favorites = rememberNavBackStack(Route(Destination.FAVORITES))
    val library = rememberNavBackStack(Route(Destination.LIBRARY))
    val stacks = mapOf(Destination.BROWSE to browse, Destination.FOLLOWS to follows, Destination.FAVORITES to favorites, Destination.LIBRARY to library)
    var selectedRoot by rememberSaveable { mutableStateOf(Destination.BROWSE) }
    val stack = stacks.getValue(selectedRoot)
    var fullscreen by rememberSaveable { mutableStateOf(false) }
    val context = LocalContext.current
    val activeSession by model.sessions.session.collectAsStateWithLifecycle()
    val privacyState by privacy.state.collectAsStateWithLifecycle()
    val backupState by model.backup.state.collectAsStateWithLifecycle()
    val pendingLink by model.pendingLink.collectAsStateWithLifecycle()
    val pendingNotification by model.pendingNotification.collectAsStateWithLifecycle()
    var followTab by rememberSaveable { mutableIntStateOf(0) }
    val localNetwork = rememberLocalNetworkAction(state.active?.host.orEmpty(), model::retry)
    fun openLink(url: String) {
        val uri = Uri.parse(url)
        val parsed = state.active?.host?.let { LinkParser.forIdentity(url, it) }
        val destination = when (parsed?.type) {
            "post" -> if (parsed.numericId != null) Route(Destination.POST, parsed.numericId.toString()) else Route(Destination.SEARCH, parsed.query?.get("tags"))
            "pool" -> poolLinkRoute(parsed)
            "topic" -> Route(if (parsed.numericId == null) Destination.FORUM else Destination.TOPIC, Json.encodeToString(ConversationLocation(parsed.numericId, parsed.query.orEmpty())))
            "reply" -> Route(if (parsed.numericId == null) Destination.REPLIES else Destination.REPLY,
                Json.encodeToString(ConversationLocation(parsed.numericId ?: parsed.query?.get("search[topic_id]")?.toLongOrNull(), parsed.query.orEmpty())))
            "comment" -> Route(if (parsed.numericId == null) Destination.COMMENTS else Destination.COMMENT,
                Json.encodeToString(ConversationLocation(parsed.numericId ?: parsed.query?.get("search[post_id]")?.toLongOrNull(), parsed.query.orEmpty())))
            "user" -> (parsed.id ?: parsed.numericId?.toString())?.let { Route(Destination.USER, it) }
            "wiki" -> (parsed.id ?: parsed.numericId?.toString())?.let { Route(Destination.WIKI, it) }
                ?: Route(Destination.WIKIS, parsed.query?.get("title") ?: parsed.query?.get("search[title]"))
            else -> null
        }
        if (destination != null) {
            if (parsed?.type == "pool") AppLog.record(DiagnosticLevel.DEBUG, "pools", "link.open", mapOf(
                "detail" to JsonPrimitive(parsed.numericId != null), "filterCount" to JsonPrimitive(parsed.query.orEmpty().size)))
            if (stack.last() != destination) stack.add(destination)
        }
        else {
            val absolute = if (uri.scheme == null) runCatching { java.net.URI(state.active?.host.orEmpty() + "/").resolve(url).toString() }.getOrNull() ?: return else url
            if (Uri.parse(absolute).scheme in setOf("http", "https")) openExternalBrowser(context, absolute)
        }
    }
    val wide = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.width.toDp() >= 600.dp }
    val travel = with(LocalDensity.current) { 40.dp.roundToPx() }
    val spatial = MaterialTheme.motionScheme.defaultSpatialSpec<IntOffset>()
    val effects = MaterialTheme.motionScheme.defaultEffectsSpec<Float>()
    fun navigate(destination: Destination, argument: String? = null) {
        val next = Route(destination, argument)
        if (stack.last() != next) stack.add(next)
    }
    fun primary(destination: Destination) { selectedRoot = destination; fullscreen = false }
    fun back() { if (stack.size > 1) stack.removeAt(stack.lastIndex) }
    LaunchedEffect(pendingLink, state.active?.id, privacyState.locked, privacyState.loading, backupState.blocked, state.editor != null, state.challenge != null) {
        if (!privacy.unlocked || model.backup.state.value.blocked || state.editor != null || state.challenge != null) return@LaunchedEffect
        val url = pendingLink
        if (url != null && state.active != null) {
            if (LinkParser.matchesIdentity(url, state.active.host)) { openLink(url); model.consumeLink(url) }
            else navigate(Destination.LINK, url)
        }
    }
    LaunchedEffect(pendingNotification, state.active?.id, privacyState.locked, privacyState.loading, backupState.blocked, state.editor != null, state.challenge != null) {
        if (!privacy.unlocked || model.backup.state.value.blocked || state.editor != null || state.challenge != null) return@LaunchedEffect
        val raw = pendingNotification ?: return@LaunchedEffect
        val route = runCatching { Json.decodeFromString<cc.neonteam.e1547.core.links.NotificationRoute>(raw) }.getOrNull()
        if (route == null || state.identities.none { it.id == route.identityId }) { model.consumeNotification(raw); return@LaunchedEffect }
        if (state.active?.id != route.identityId) { model.switchIdentity(route.identityId); return@LaunchedEffect }
        followTab = 1
        selectedRoot = Destination.FOLLOWS
        while (follows.size > 1) follows.removeAt(follows.lastIndex)
        if (route.expression.isNotEmpty()) {
            val destination = cc.neonteam.e1547.feature.follows.savedExpressionRoute(route.expression, unseen = 1)
            AppLog.record(DiagnosticLevel.DEBUG, "follows", "notification.open", mapOf("destination" to JsonPrimitive(destination.destination.name)))
            follows.add(destination)
        }
        route.postId?.let { follows.add(Route(Destination.POST, it.toString())) }
        model.consumeNotification(raw)
    }
    val density = LocalDensity.current
    val dragClose = remember { DragCloseSignal() }
    val postDismiss = remember(density, dragClose) { postDismissMetadata(density, dragClose) }
    val decorated = stacks.mapValues { (root, rootStack) ->
        key(root) {
            rememberDecoratedNavEntries(backStack = rootStack,
                entryDecorators = listOf(rememberSaveableStateHolderNavEntryDecorator(), rememberViewModelStoreNavEntryDecorator()),
                entryProvider = entryProvider {
                    entry<Route>(clazzContentKey = { route: Route -> "${root.name}:$route" }, metadata = { route -> mapOf("primary" to (route.destination in primaryDestinations), "root" to root.name) +
                        if (route.destination == Destination.POST) postDismiss else emptyMap() }) { route ->
                        val selectionBack = remember { SelectionBackOwner() }
                        val entryTitle = remember { EntryTitleOwner() }
                        CompositionLocalProvider(LocalSelectionBack provides selectionBack, LocalEntryTitle provides entryTitle) {
                        Scaffold(contentWindowInsets = if (fullscreen && route.destination == Destination.POST) WindowInsets(0, 0, 0, 0) else ScaffoldDefaults.contentWindowInsets,
                            topBar = { if (!fullscreen || route.destination != Destination.POST) DestinationTopBar(route, state, activeSession, { if (!selectionBack.handle()) back() }, ::navigate, entryTitle.text) }) { contentPadding ->
                            Column(Modifier.fillMaxSize().padding(contentPadding).consumeWindowInsets(contentPadding).imePadding()) {
                                if (localNetwork.denied) LocalNetworkNotice(localNetwork)
                                else if (state.error == AppError.MISSING_CREDENTIALS) {
                                    ListItem(content = { Text(errorText(AppError.MISSING_CREDENTIALS)) }, trailingContent = {
                                        TextButton({ state.active?.let(model::editIdentity) }) { Text(stringResource(R.string.account_sign_in)) }
                                    })
                                }
                                else if (state.error != null) ErrorNotice(state.error, localNetwork.request, { model.openChallenge() })
                                else if (state.connection == ConnectionState.LOADING) LinearProgressIndicator(Modifier.fillMaxWidth())
                                DestinationContent(route, state, model, ::navigate, fullscreen, { fullscreen = it }, ::openLink, ::back, followTab, { followTab = it })
                            }
                        }
                        }
                    }
                })
        }
    }
    Scaffold(contentWindowInsets = WindowInsets(0, 0, 0, 0), bottomBar = {
        if (!fullscreen) Column {
        if ((stack.lastOrNull() as? Route)?.destination != Destination.TASKS) cc.neonteam.e1547.feature.tasks.TaskProgress(identityId = state.active?.id, onOpen = { navigate(Destination.TASKS) })
        if (!wide) NavigationBar {
            primaryDestinations.forEach { destination ->
                NavigationBarItem(selected = selectedRoot == destination, onClick = { primary(destination) },
                    icon = { AppIcon(destination.icon) }, label = { Text(stringResource(destination.title)) })
            }
        }
        }
    }) { padding ->
        Row(Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding)) {
            if (wide && !fullscreen) NavigationRail {
                primaryDestinations.forEach { destination ->
                    NavigationRailItem(selected = selectedRoot == destination, onClick = { primary(destination) },
                        icon = { AppIcon(destination.icon) }, label = { Text(stringResource(destination.title)) })
                }
            }
            PostTransitionHost(Modifier.weight(1f), dragClose) { shared ->
            NavDisplay(entries = decorated.getValue(selectedRoot), onBack = ::back, sharedTransitionScope = shared,
                transitionSpec = {
                    val fromPrimary = initialState.entries.lastOrNull()?.metadata?.get("primary") == true
                    val toPrimary = targetState.entries.lastOrNull()?.metadata?.get("primary") == true
                    val switchesRoot = initialState.entries.lastOrNull()?.metadata?.get("root") != targetState.entries.lastOrNull()?.metadata?.get("root")
                    if (switchesRoot || fromPrimary && toPrimary) fadeIn(effects) togetherWith fadeOut(effects)
                    else (slideInHorizontally(spatial) { travel } + fadeIn(effects)) togetherWith
                        (slideOutHorizontally(spatial) { -travel } + fadeOut(effects))
                },
                popTransitionSpec = {
                    (slideInHorizontally(spatial) { -travel } + fadeIn(effects)) togetherWith
                        (slideOutHorizontally(spatial) { travel } + fadeOut(effects))
                },
                // Keep Navigation3's interactive predictive-back transform.
                modifier = Modifier.fillMaxSize())
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun DestinationTopBar(route: Route, state: AppState, session: NativeSession?, back: () -> Unit, navigate: (Destination, String?) -> Unit, titleText: String? = null) {
    var accountMenu by remember { mutableStateOf(false) }
    val message = if (route.destination == Destination.MESSAGE) runCatching { Json.decodeFromString<MessageTarget>(route.argument.orEmpty()) }.getOrNull() else null
    val title = message?.let { if (it.forum) { if (it.editId == null) R.string.community_write_reply else R.string.community_edit_reply }
        else { if (it.editId == null) R.string.community_write_comment else R.string.community_edit_comment } } ?: route.destination.title
    TopAppBar(title = { Text(titleText ?: stringResource(title)) }, navigationIcon = {
        if (route.destination !in primaryDestinations) IconButton(onClick = back) { AppIcon(R.drawable.ic_back, stringResource(R.string.action_back)) }
    }, actions = {
        if (route.destination != Destination.SEARCH) IconButton(onClick = { navigate(Destination.SEARCH, null) }) {
            AppIcon(R.drawable.ic_search, stringResource(R.string.nav_search))
        }
        Box {
            IconButton(onClick = { accountMenu = true }) {
                val avatar = state.avatarUrl
                if (avatar == null) AppIcon(R.drawable.ic_account, stringResource(R.string.action_account_menu))
                else {
                    var loaded by remember(avatar, session?.generation) { mutableStateOf(false) }
                    Box(contentAlignment = Alignment.Center) {
                        if (!loaded) AppIcon(R.drawable.ic_account, stringResource(R.string.action_account_menu))
                        AsyncImage(model = session?.let { imageRequest(LocalContext.current, it, avatar) },
                            contentDescription = stringResource(R.string.action_account_menu).takeIf { loaded }, onLoading = { loaded = false }, onSuccess = { loaded = true }, onError = { loaded = false },
                            contentScale = ContentScale.Crop, modifier = Modifier.size(32.dp).clip(CircleShape).alpha(if (loaded) 1f else 0f))
                    }
                }
            }
            DropdownMenu(expanded = accountMenu, onDismissRequest = { accountMenu = false }) {
                listOf(Destination.ACCOUNTS, Destination.SETTINGS, Destination.BLACKLIST, Destination.ABOUT).forEach { destination ->
                    DropdownMenuItem(text = { Text(stringResource(destination.title)) }, onClick = { accountMenu = false; navigate(destination, null) })
                }
                if (BuildConfig.DEBUG) DropdownMenuItem(text = { Text(stringResource(R.string.debug_media_probes)) }, onClick = { accountMenu = false; navigate(Destination.PROBES, null) })
            }
        }
    })
}

@Composable
private fun DestinationContent(route: Route, state: AppState, model: AppViewModel, navigate: (Destination, String?) -> Unit,
    fullscreen: Boolean, onFullscreen: (Boolean) -> Unit, openLink: (String) -> Unit, back: () -> Unit, followTab: Int, selectFollowTab: (Int) -> Unit) {
    when (route.destination) {
        Destination.BROWSE, Destination.HOME, Destination.HOT, Destination.SEARCH -> state.active?.let { identity ->
            PostsScreen(identity.id, when (route.destination) { Destination.SEARCH -> "search"; Destination.HOT -> "hot"; else -> "home" }, route.argument.orEmpty(),
                onOpenPost = { navigate(Destination.POST, it.toString()) }, onChallenge = { model.openChallenge() }, onOpenLink = openLink, onSignIn = model::addSignIn,
                onReport = { navigate(Destination.REPORT, Json.encodeToString(it)) })
        }
        Destination.POST -> state.active?.let { identity ->
            val gallery = if (route.argument?.toLongOrNull() == null) runCatching { Json.decodeFromString<PostGalleryTarget>(route.argument.orEmpty()) }.getOrNull() else null
            (route.argument?.toLongOrNull() ?: gallery?.id)?.let { id -> PostDetailScreen(identity.id, id, fullscreen, onFullscreen,
                onOpenPost = { navigate(Destination.POST, it.toString()) }, onSearch = { navigate(Destination.SEARCH, it) },
                onOpenLink = openLink, onChallenge = { model.openChallenge() }, onClose = back, onSignIn = model::addSignIn,
                onEdit = { navigate(Destination.POST_EDIT, it.toString()) }, onTagInfo = { navigate(Destination.TAG, it) },
                onReport = { id, flag -> navigate(if (flag) Destination.FLAG else Destination.REPORT, Json.encodeToString(ReportTarget("post", id, flag))) },
                gallery = gallery?.query, onOpenGallery = { query, id -> navigate(Destination.POST, Json.encodeToString(PostGalleryTarget(id, query))) }) }
        }
        Destination.POOLS -> state.active?.let { identity ->
            val poolId = route.argument?.toLongOrNull()
            val query = if (poolId == null) runCatching { Json.decodeFromString<Map<String, String>>(route.argument.orEmpty()) }.getOrDefault(emptyMap()) else emptyMap()
            PoolScreen(identity.id, poolId, { navigate(Destination.POOLS, it.toString()) },
                { navigate(Destination.POOL_POSTS, it.toString()) }, openLink, { model.openChallenge() }, initialQuery = query)
        }
        Destination.POOL_POSTS -> state.active?.let { identity ->
            PoolReaderLocation.fromArgument(route.argument)?.let { location ->
                PoolReaderScreen(identity.id, location.id, { model.openChallenge() }) {
                    PostsScreen(identity.id, "pool", location.initialQuery, onOpenPost = { navigate(Destination.POST, it.toString()) }, onChallenge = { model.openChallenge() },
                        onOpenLink = openLink, onSignIn = model::addSignIn, onReport = { navigate(Destination.REPORT, Json.encodeToString(it)) },
                        onPoolInfo = { navigate(Destination.POOLS, location.id.toString()) })
                }
            }
        }
        Destination.POST_EDIT -> state.active?.let { identity ->
            route.argument?.toLongOrNull()?.let { id -> PostEditorScreen(identity.id, id, back, openLink, { model.openChallenge() }) }
        }
        Destination.COMMENTS, Destination.COMMENT, Destination.FORUM, Destination.TOPIC, Destination.REPLIES, Destination.REPLY -> state.active?.let { identity ->
            val location = runCatching { Json.decodeFromString<ConversationLocation>(route.argument.orEmpty()) }.getOrNull() ?: ConversationLocation(route.argument?.toLongOrNull())
            val kind = when (route.destination) {
                Destination.COMMENT -> ConversationKind.COMMENT
                Destination.FORUM -> ConversationKind.TOPICS
                Destination.TOPIC -> ConversationKind.TOPIC
                Destination.REPLY -> ConversationKind.REPLY
                Destination.REPLIES -> ConversationKind.REPLIES
                else -> ConversationKind.COMMENTS
            }
            ConversationScreen(identity.id, kind, location.id, openLink,
                { navigate(Destination.MESSAGE, Json.encodeToString(it)) },
                { navigate(Destination.REPORT, Json.encodeToString(it)) }, model::addSignIn, { model.openChallenge() }, initialQuery = location.query)
        }
        Destination.USER, Destination.WIKI, Destination.WIKIS, Destination.TAG -> state.active?.let { identity ->
            val kind = when (route.destination) { Destination.USER -> DiscoveryKind.USER; Destination.WIKIS -> DiscoveryKind.WIKIS; Destination.TAG -> DiscoveryKind.TAG; else -> DiscoveryKind.WIKI }
            DiscoveryScreen(identity.id, kind, route.argument.orEmpty(), openLink, { navigate(Destination.SEARCH, it) },
                { navigate(Destination.REPORT, Json.encodeToString(it)) }, model::addSignIn, { model.openChallenge() })
        }
        Destination.MESSAGE -> state.active?.let { identity ->
            runCatching { Json.decodeFromString<MessageTarget>(route.argument.orEmpty()) }.getOrNull()?.let { MessageEditorScreen(identity.id, it, back, openLink, { model.openChallenge() }) }
        }
        Destination.REPORT, Destination.FLAG -> state.active?.let { identity ->
            runCatching { Json.decodeFromString<ReportTarget>(route.argument.orEmpty()) }.getOrNull()?.let { ReportScreen(identity.id, it, back, openLink, model::addSignIn, { model.openChallenge() }) }
        }
        Destination.BLACKLIST -> state.active?.let { BlacklistScreen(it.id, back, { model.openChallenge() }) }
        Destination.FOLLOWS, Destination.BOOKMARKS, Destination.TIMELINE, Destination.SUBSCRIPTIONS -> state.active?.let { identity ->
            val separateRoute = route.destination == Destination.TIMELINE || route.destination == Destination.SUBSCRIPTIONS
            var routeTab by rememberSaveable(route.destination) { mutableIntStateOf(if (route.destination == Destination.SUBSCRIPTIONS) 1 else 0) }
            cc.neonteam.e1547.feature.follows.FollowsScreen(identity.id, route.destination == Destination.BOOKMARKS,
                if (separateRoute) routeTab else followTab, { if (separateRoute) routeTab = it else selectFollowTab(it) },
                onSearch = { navigate(Destination.SEARCH, it) }, onPost = { navigate(Destination.POST, it.toString()) }, onOpenLink = openLink,
                onOpenFollow = { navigate(it.destination, it.argument) },
                onChallenge = { model.openChallenge() }, onSignIn = model::addSignIn, onReport = { navigate(Destination.REPORT, Json.encodeToString(it)) })
        }
        Destination.HISTORY -> state.active?.let { identity -> cc.neonteam.e1547.feature.history.HistoryScreen(identity.id, openLink) }
        Destination.FAVORITES -> if (state.active?.isGuest == false) {
            PostsScreen(state.active.id, "favorites", onOpenPost = { navigate(Destination.POST, it.toString()) }, onChallenge = { model.openChallenge() },
                onOpenLink = openLink, onSignIn = model::addSignIn, onReport = { navigate(Destination.REPORT, Json.encodeToString(it)) })
        } else Column {
            EmptyContent(R.string.account_sign_in_required, Modifier.weight(1f))
            Button(onClick = model::addSignIn, modifier = Modifier.fillMaxWidth().padding(16.dp).heightIn(min = 56.dp)) { Text(stringResource(R.string.account_sign_in)) }
        }
        Destination.LIBRARY -> LibraryScreen { navigate(it, null) }
        Destination.ACCOUNTS -> AccountsScreen(state.identities, state.active?.id, model::switchIdentity, model::editIdentity, model::removeIdentity)
        Destination.TASKS -> cc.neonteam.e1547.feature.tasks.TasksScreen(identityId = state.active?.id, onOpenPost = { navigate(Destination.POST, it.toString()) },
            onChallenge = { model.openChallenge() }, onCredentials = { state.active?.let(model::editIdentity) })
        Destination.SETTINGS -> LazyColumn {
            item { Text(stringResource(R.string.settings_appearance), Modifier.padding(16.dp), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary) }
            item { ThemePicker(state.settings.theme, { model.theme(it) }, Modifier.padding(horizontal = 16.dp)) }
            item { HorizontalDivider(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) }
            item { cc.neonteam.e1547.feature.settings.ReadingSettings() }
            item { cc.neonteam.e1547.feature.privacy.PrivacySettings() }
            item { cc.neonteam.e1547.feature.settings.BackupSettings() }
            item { cc.neonteam.e1547.feature.tasks.DownloadDirectorySetting() }
            item { VideoSettings(state.settings.muted, state.settings.videoQualityPixels, { model.muteVideos(it) }, { model.videoQuality(it) }) }
            item { HorizontalDivider(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) }
            item { ListItem(content = { Text(stringResource(R.string.settings_upvote_favorites)) }, trailingContent = { Switch(state.settings.upvoteFavorites, model::upvoteFavorites) }) }
            item { ListItem(content = { Text(stringResource(R.string.settings_swipe_to_close)) },
                supportingContent = { Text(stringResource(if (state.settings.swipeToClose) R.string.settings_swipe_to_close_on else R.string.settings_swipe_to_close_off)) },
                trailingContent = { Switch(state.settings.swipeToClose, model::swipeToClose) }) }
            item { val cache by model.cacheState.collectAsStateWithLifecycle(); CacheSetting(cache, model::measureCache, model::clearCache) }
            item { HorizontalDivider(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) }
            item { cc.neonteam.e1547.feature.diagnostics.DiagnosticsSettings(onOpenLogs = { navigate(Destination.LOGS, null) }) }
            item { ListItem(content = { Text(stringResource(R.string.nav_accounts)) }, supportingContent = {
                Text(state.active?.username?.ifEmpty { stringResource(R.string.account_guest) } ?: stringResource(R.string.account_guest))
            }, modifier = Modifier.clickable { navigate(Destination.ACCOUNTS, null) }) }
        }
        Destination.ABOUT -> cc.neonteam.e1547.feature.about.AboutScreen(onOpenLogs = { navigate(Destination.LOGS, null) })
        Destination.LOGS -> cc.neonteam.e1547.feature.diagnostics.DiagnosticsScreen()
        Destination.LINK -> LinkScreen(route.argument.orEmpty(), state.active?.host)
        Destination.PROBES -> if (BuildConfig.DEBUG) MediaProbeScreen()
    }
}

@Composable
private fun LibraryScreen(navigate: (Destination) -> Unit) {
    val entries = listOf(Destination.POOLS to R.string.library_pools_description, Destination.BOOKMARKS to R.string.library_bookmarks_description,
        Destination.FORUM to R.string.library_forum_description, Destination.COMMENTS to R.string.library_comments_description,
        Destination.WIKIS to R.string.library_wiki_description, Destination.HISTORY to R.string.library_history_description, Destination.TASKS to R.string.library_tasks_description)
    LazyColumn {
        items(entries, key = { it.first.name }) { (destination, description) ->
            ListItem(content = { Text(stringResource(destination.title)) }, supportingContent = { Text(stringResource(description)) },
                modifier = Modifier.clickable { navigate(destination) })
        }
    }
}
@Composable
private fun EmptyContent(text: Int, modifier: Modifier = Modifier) {
    Box(modifier.fillMaxSize().padding(32.dp), contentAlignment = Alignment.Center) {
        Text(stringResource(text), style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}
@Composable
private fun LinkScreen(url: String, activeHost: String?) {
    val context = LocalContext.current
    Column(Modifier.fillMaxSize().padding(20.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Text(url, style = MaterialTheme.typography.bodyLarge)
        if (Uri.parse(url).host != activeHost?.let { Uri.parse(it).host }) Text(stringResource(R.string.link_host_mismatch))
        TextButton(onClick = { openExternalBrowser(context, url) }) { Text(stringResource(R.string.action_open_browser)) }
    }
}
