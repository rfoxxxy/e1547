package cc.neonteam.e1547.ui.navigation

import kotlin.math.abs
import kotlin.math.sign

/** The reference's drag-to-dismiss constants and rules; distances in dp, velocities in dp/s. */
object SwipeToClose {
    /** The drag distance a whole back gesture (progress 1) stands for. */
    const val TRAVEL = 1000f
    const val CLOSE_DISTANCE = 120f
    const val CLOSE_VELOCITY = 700f
    /** Where the shrink and fade reach their end. */
    const val PROGRESS_DISTANCE = 240f
    const val SCALE_LOSS = 0.28f
    const val FADE_RATE = 2f

    /** A gesture may drag the page only when it started at the top, unzoomed, away from the system's own edge gestures. */
    fun eligible(enabled: Boolean, atTop: Boolean, zoomed: Boolean, inSystemGestureArea: Boolean): Boolean =
        enabled && atTop && !zoomed && !inSystemGestureArea

    fun closes(offset: Float, velocity: Float): Boolean = when {
        abs(offset) > CLOSE_DISTANCE -> true
        offset == 0f -> false
        else -> velocity.sign == offset.sign && abs(velocity) > CLOSE_VELOCITY
    }

    fun progress(offset: Float): Float = (abs(offset) / PROGRESS_DISTANCE).coerceIn(0f, 1f)
    fun scale(offset: Float): Float = 1f - SCALE_LOSS * progress(offset)
    fun chromeAlpha(offset: Float): Float = (1f - progress(offset) * FADE_RATE).coerceIn(0f, 1f)

    /** The predictive back progress that moves the page by [offset]. */
    fun seek(offset: Float): Float = (offset / TRAVEL).coerceIn(0f, 1f)
}
