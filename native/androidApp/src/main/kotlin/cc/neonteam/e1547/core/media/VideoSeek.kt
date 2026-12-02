package cc.neonteam.e1547.core.media

fun videoSeekTarget(position: Long, duration: Long, offset: Long): Long {
    val target = (position + offset).coerceAtLeast(0)
    return if (duration > 0) target.coerceAtMost(duration) else target
}
