package cc.neonteam.e1547.core.links

import kotlinx.serialization.Serializable

@Serializable
data class NotificationRoute(val identityId: String, val expression: String, val postId: Long? = null)
const val NOTIFICATION_ROUTE = "cc.neonteam.e1547.NOTIFICATION_ROUTE"
