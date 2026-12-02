package cc.neonteam.e1547.ui.navigation

import androidx.compose.animation.AnimatedContentTransitionScope
import androidx.compose.animation.ContentTransform
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.SharedTransitionLayout
import androidx.compose.animation.SharedTransitionScope
import androidx.compose.animation.core.Easing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.tween
import androidx.compose.animation.scaleOut
import androidx.compose.animation.slideOutVertically
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.navigation3.scene.Scene
import androidx.navigation3.ui.LocalNavAnimatedContentScope
import androidx.navigation3.ui.NavDisplay
import androidx.navigation3.ui.defaultPredictivePopTransitionSpec
import androidx.navigationevent.DirectNavigationEventInput
import androidx.navigationevent.NavigationEvent
import androidx.navigationevent.NavigationEventDispatcher
import androidx.navigationevent.NavigationEventTransitionState
import androidx.navigationevent.compose.LocalNavigationEventDispatcherOwner
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/** Present only inside the app's navigation host: post images morph between screens and posts can be dragged closed. */
class PostTransitions(val shared: SharedTransitionScope, val dragClose: DragCloseSignal)
val LocalPostTransitions = staticCompositionLocalOf<PostTransitions?> { null }

/**
 * Set while the app's own drag-to-close drives a back gesture. A system back can carry no edge as
 * well (a long-pressed 3-button Back on API 36+), so the edge alone cannot pick the drag's pop animation.
 */
class DragCloseSignal { internal var active = false }

/** Hosts a NavDisplay whose post screens share their images and close by dragging. */
@Composable
fun PostTransitionHost(modifier: Modifier = Modifier, signal: DragCloseSignal = remember { DragCloseSignal() }, content: @Composable (SharedTransitionScope) -> Unit) {
    SharedTransitionLayout(modifier) {
        val transitions = remember(this, signal) { PostTransitions(this, signal) }
        CompositionLocalProvider(LocalPostTransitions provides transitions) { content(this) }
    }
}

/** The reference's content hero: a grid tile and the post's image are one element across navigation. */
// Reads composition locals (the host and the entry's animated scope), so it cannot be a plain Modifier extension.
@Suppress("ModifierFactoryExtensionFunction")
@Composable
fun postHero(postId: Long, enabled: Boolean = true): Modifier {
    val transitions = LocalPostTransitions.current ?: return Modifier
    if (!enabled) return Modifier
    val scope = LocalNavAnimatedContentScope.current
    return with(transitions.shared) { Modifier.sharedElement(rememberSharedContentState("post-media:$postId"), scope) }
}

/**
 * Entry metadata for a post: the app's drag-to-close (flagged by [signal]) moves the page down with
 * the finger and shrinks it over the previous screen; every system back keeps the default.
 */
fun postDismissMetadata(density: Density, signal: DragCloseSignal): Map<String, Any> {
    val travel = with(density) { SwipeToClose.TRAVEL.dp.roundToPx() }
    // The seek fraction is the drag over the whole travel; the shrink completes at the progress distance.
    val shrink = Easing { fraction -> (fraction * SwipeToClose.TRAVEL / SwipeToClose.PROGRESS_DISTANCE).coerceAtMost(1f) }
    @Suppress("UNCHECKED_CAST")
    val edgeSpec = defaultPredictivePopTransitionSpec<Any>() as AnimatedContentTransitionScope<Scene<*>>.(Int) -> ContentTransform
    val spec: AnimatedContentTransitionScope<Scene<*>>.(Int) -> ContentTransform = { edge ->
        if (signal.active && edge == NavigationEvent.EDGE_NONE) ContentTransform(
            targetContentEnter = EnterTransition.None,
            initialContentExit = slideOutVertically(tween(DISMISS_MILLIS, easing = LinearEasing)) { travel } +
                scaleOut(tween(DISMISS_MILLIS, easing = shrink), targetScale = 1f - SwipeToClose.SCALE_LOSS),
            targetContentZIndex = -1f, sizeTransform = null)
        else edgeSpec(this, edge)
    }
    return NavDisplay.predictivePopTransitionSpec(spec)
}
private const val DISMISS_MILLIS = 300

/**
 * Drives a post's drag-to-close as a back gesture of the enclosing NavDisplay, so the previous
 * screen shows beneath the dragged page and a completed drag pops exactly like Back.
 */
@Stable
class DragDismiss internal constructor(private val dispatcher: NavigationEventDispatcher, private val density: Density,
    private val scope: CoroutineScope, private val signal: DragCloseSignal) {
    internal val input = DirectNavigationEventInput()
    /** The page's current drag in pixels; read it where the page draws. */
    var offset by mutableFloatStateOf(0f)
        private set
    var dragging by mutableStateOf(false)
        private set
    /** From the first drag until the page settles back or leaves; the hero stays off so the page follows the finger. */
    var engaged by mutableStateOf(false)
        private set
    private var settle: Job? = null

    /** Moves the page by [delta] pixels and returns how much of it the drag took. */
    fun drag(delta: Float): Float {
        if (!dragging) {
            if (delta <= 0f || dispatcher.transitionState.value !is NavigationEventTransitionState.Idle) return 0f
            settle?.cancel()
            offset = 0f
            dragging = true
            engaged = true
            signal.active = true
            input.backStarted(event())
        }
        val next = (offset + delta).coerceAtLeast(0f)
        val taken = next - offset
        offset = next
        input.backProgressed(event())
        return taken
    }

    /** Ends the drag with a fling of [velocity] pixels per second; true when the page closes. */
    fun release(velocity: Float): Boolean {
        if (!dragging) return false
        dragging = false
        val closes = with(density) { SwipeToClose.closes(offset.toDp().value, velocity.toDp().value) }
        if (closes) input.backCompleted()
        else {
            input.backCancelled()
            settle = scope.launch {
                animate(offset, 0f, animationSpec = tween(DISMISS_MILLIS)) { value, _ -> offset = value }
                engaged = false; signal.active = false
            }
        }
        return closes
    }

    internal fun abandon() {
        if (dragging) { dragging = false; engaged = false; offset = 0f; input.backCancelled() }
        // A closed page is disposed after its pop, which is when its drag ends for good.
        signal.active = false
    }

    private fun event() = NavigationEvent(swipeEdge = NavigationEvent.EDGE_NONE,
        progress = with(density) { SwipeToClose.seek(offset.toDp().value) })
}

/** The post's drag-to-close, or null when the setting is off or no navigation host can close it. */
@Composable
fun rememberDragDismiss(enabled: Boolean): DragDismiss? {
    val transitions = LocalPostTransitions.current
    if (!enabled || transitions == null) return null
    val dispatcher = LocalNavigationEventDispatcherOwner.current?.navigationEventDispatcher ?: return null
    val density = LocalDensity.current
    val scope = rememberCoroutineScope()
    val dismiss = remember(dispatcher, density, scope, transitions) { DragDismiss(dispatcher, density, scope, transitions.dragClose) }
    DisposableEffect(dismiss) {
        dispatcher.addInput(dismiss.input)
        onDispose { dismiss.abandon(); dispatcher.removeInput(dismiss.input) }
    }
    return dismiss
}
