package cc.neonteam.e1547.feature.community

import androidx.annotation.StringRes
import cc.neonteam.e1547.R
import e1547.api.ApiUser

sealed interface ProfileValue {
    data class Count(val value: Int) : ProfileValue
    data class Feedback(val positive: Int, val neutral: Int, val negative: Int) : ProfileValue
    data class Labels(val labels: List<Int>) : ProfileValue
}

data class ProfileStat(@param:StringRes val label: Int, val value: ProfileValue)

/** The profile's counts and flags with the reference's rules for which of them to show. */
object ProfileStats {
    fun rows(user: ApiUser): List<ProfileStat> = buildList {
        fun count(@StringRes label: Int, value: Int?) { if (value != null) add(ProfileStat(label, ProfileValue.Count(value))) }
        count(R.string.nav_favorites, user.favoriteCount)
        count(R.string.user_uploads, user.postUploadCount)
        count(R.string.user_edits, user.postUpdateCount)
        count(R.string.community_comments, user.commentCount)
        count(R.string.community_replies, user.forumPostCount)
        count(R.string.user_pool_edits, user.poolUpdateCount?.takeIf { it != 0 })
        count(R.string.user_artist_edits, user.artistUpdateCount?.takeIf { it != 0 })
        count(R.string.user_wiki_edits, user.wikiUpdateCount?.takeIf { it != 0 })
        count(R.string.user_note_edits, user.noteUpdateCount?.takeIf { it != 0 })
        count(R.string.user_upload_karma, user.uploadKarma)
        count(R.string.user_upload_slots, if (user.canUploadFree) null else user.uploadSlots)
        val feedback = ProfileValue.Feedback(user.positiveFeedbackCount ?: 0, user.neutralFeedbackCount ?: 0, user.negativeFeedbackCount ?: 0)
        if (feedback.positive + feedback.neutral + feedback.negative > 0) add(ProfileStat(R.string.user_feedback, feedback))
        val permissions = listOfNotNull(R.string.user_permission_approve.takeIf { user.canApprovePosts },
            R.string.user_permission_unrestricted.takeIf { user.canUploadFree })
        if (permissions.isNotEmpty()) add(ProfileStat(R.string.user_permissions, ProfileValue.Labels(permissions)))
        val status = listOfNotNull(R.string.user_status_banned.takeIf { user.banned }, R.string.user_status_unactivated.takeIf { !user.verified })
        if (status.isNotEmpty()) add(ProfileStat(R.string.user_status, ProfileValue.Labels(status)))
    }
}
