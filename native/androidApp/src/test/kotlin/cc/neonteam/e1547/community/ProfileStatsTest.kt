package cc.neonteam.e1547.community

import cc.neonteam.e1547.R
import cc.neonteam.e1547.feature.community.ProfileStat
import cc.neonteam.e1547.feature.community.ProfileStats
import cc.neonteam.e1547.feature.community.ProfileValue
import e1547.api.ApiUser
import org.junit.Assert.*
import org.junit.Test

class ProfileStatsTest {
    private val base = ApiUser(1, "uploader", null, false, null, null, "", "Member", favoriteCount = 2, postUpdateCount = 0,
        postUploadCount = 1, forumPostCount = 0, commentCount = 0)
    private fun labels(user: ApiUser) = ProfileStats.rows(user).map { it.label }

    @Test fun aProfileListsWhatTheServerKnowsAndLeavesOutEmptyCounts() {
        val rows = ProfileStats.rows(base.copy(poolUpdateCount = 0, wikiUpdateCount = 31, uploadKarma = 12, uploadSlots = 7,
            positiveFeedbackCount = 3, negativeFeedbackCount = 1, canApprovePosts = true, verified = false))
        assertEquals(listOf(
            ProfileStat(R.string.nav_favorites, ProfileValue.Count(2)),
            ProfileStat(R.string.user_uploads, ProfileValue.Count(1)),
            ProfileStat(R.string.user_edits, ProfileValue.Count(0)),
            ProfileStat(R.string.community_comments, ProfileValue.Count(0)),
            ProfileStat(R.string.community_replies, ProfileValue.Count(0)),
            ProfileStat(R.string.user_wiki_edits, ProfileValue.Count(31)),
            ProfileStat(R.string.user_upload_karma, ProfileValue.Count(12)),
            ProfileStat(R.string.user_upload_slots, ProfileValue.Count(7)),
            ProfileStat(R.string.user_feedback, ProfileValue.Feedback(3, 0, 1)),
            ProfileStat(R.string.user_permissions, ProfileValue.Labels(listOf(R.string.user_permission_approve))),
            ProfileStat(R.string.user_status, ProfileValue.Labels(listOf(R.string.user_status_unactivated))),
        ), rows)
    }

    @Test fun editCountsShowOnlyWhenKnownAndNonZero() {
        assertEquals(listOf(R.string.user_pool_edits, R.string.user_artist_edits, R.string.user_wiki_edits, R.string.user_note_edits),
            labels(base.copy(poolUpdateCount = 1, artistUpdateCount = 2, wikiUpdateCount = 3, noteUpdateCount = 4)).drop(5))
        assertEquals(emptyList<Int>(), labels(base.copy(poolUpdateCount = 0, artistUpdateCount = null, wikiUpdateCount = 0, noteUpdateCount = 0)).drop(5))
    }

    @Test fun karmaShowsWhenKnownEvenAtZeroAndSlotsHideForUnrestrictedUploaders() {
        assertEquals(listOf(ProfileStat(R.string.user_upload_karma, ProfileValue.Count(0)), ProfileStat(R.string.user_upload_slots, ProfileValue.Count(0))),
            ProfileStats.rows(base.copy(uploadKarma = 0, uploadSlots = 0)).drop(5))
        assertEquals(listOf(R.string.user_permissions), labels(base.copy(uploadSlots = 10, canUploadFree = true)).drop(5))
    }

    @Test fun feedbackShowsWhenAnyKindIsAboveZero() {
        assertEquals(emptyList<Int>(), labels(base.copy(positiveFeedbackCount = 0, neutralFeedbackCount = 0, negativeFeedbackCount = 0)).drop(5))
        assertEquals(listOf(ProfileStat(R.string.user_feedback, ProfileValue.Feedback(0, 2, 0))),
            ProfileStats.rows(base.copy(neutralFeedbackCount = 2)).drop(5))
    }

    @Test fun permissionsAndStatusListEveryFlagInReferenceOrder() {
        assertEquals(listOf(
            ProfileStat(R.string.user_permissions, ProfileValue.Labels(listOf(R.string.user_permission_approve, R.string.user_permission_unrestricted))),
            ProfileStat(R.string.user_status, ProfileValue.Labels(listOf(R.string.user_status_banned, R.string.user_status_unactivated))),
        ), ProfileStats.rows(base.copy(canApprovePosts = true, canUploadFree = true, banned = true, verified = false)).drop(5))
        assertEquals("A verified, unbanned user has no status line", emptyList<Int>(), labels(base).drop(5))
    }
}
