package cc.neonteam.e1547.tasks

import cc.neonteam.e1547.core.files.DownloadNames
import cc.neonteam.e1547.feature.posts.*
import cc.neonteam.e1547.feature.tasks.*
import e1547.api.ApiPost
import org.junit.Assert.*
import org.junit.Test

class TaskRulesTest {
    @Test fun filenamesKeepArtistOrderAndOnlyRemoveReferenceWarningTags() {
        val post = ApiPost(1042, null, null, emptyList(), fileExtension = "png", tags = mapOf("artist" to listOf("zebra", "avoid_posting", "alpha", "sound_warning")))
        assertEquals("zebra, alpha - 1042.png", DownloadNames.forPost(post))
        assertEquals("1042.png", DownloadNames.forPost(post.copy(tags = emptyMap())))
        assertEquals("a_b_c - 1042.png", DownloadNames.displayName("a/b\\c - 1042.png"))
    }
    @Test fun downloadNamesReplaceReservedCharactersAndFallBackPast255Utf8Bytes() {
        assertEquals("a_b_c_d_e_f_g_h_i_j_k_l - 1.png", DownloadNames.displayName("a/b\\c:d*e?f\"g<h>i|j\u0000k\u001Fl - 1.png"))
        assertEquals("a b.c - 1.png", DownloadNames.displayName("a b.c - 1.png"))
        fun named(artist: String) = DownloadNames.forPost(ApiPost(1042, null, null, emptyList(), fileExtension = "png", tags = mapOf("artist" to listOf(artist))))
        val fits = "x".repeat(255 - " - 1042.png".length)
        assertEquals("$fits - 1042.png", named(fits))
        assertEquals("1042.png", named(fits + "x"))
        assertEquals("1042.png", named("\u00e9".repeat(123)))
    }
    @Test fun queuedLaneSkipsSameActionWhileOppositeFavoriteAndDownloadKeepTheirOwnLanes() {
        fun task(action: TaskAction, post: Long, status: TaskStatus = TaskStatus.PENDING, id: Long = 0, owner: String = "a") = TaskRecord(id = id, identityId = owner,
            ownerHost = "https://example.invalid", ownerUsername = "reader", action = action, postId = post, createdAt = 0, batchId = "batch", status = status)
        val queued = listOf(task(TaskAction.FAVORITE, 1, id = 1), task(TaskAction.DOWNLOAD, 2, TaskStatus.RUNNING, id = 2), task(TaskAction.FAVORITE, 3, TaskStatus.FAILED, id = 3),
            task(TaskAction.UNFAVORITE, 4, TaskStatus.PUBLISHING, id = 5), task(TaskAction.FAVORITE, 4, id = 4), task(TaskAction.DOWNLOAD, 5, TaskStatus.WAITING_FOLDER, id = 6))
        val requests = listOf(task(TaskAction.FAVORITE, 1), task(TaskAction.DOWNLOAD, 1), task(TaskAction.UNFAVORITE, 1), task(TaskAction.FAVORITE, 1),
            task(TaskAction.DOWNLOAD, 2), task(TaskAction.FAVORITE, 3), task(TaskAction.FAVORITE, 3), task(TaskAction.UNFAVORITE, 4), task(TaskAction.FAVORITE, 4),
            task(TaskAction.DOWNLOAD, 5), task(TaskAction.FAVORITE, 1, owner = "b"))
        assertEquals(listOf(1, 2, 3, 5, 8, 10), freshTasks(queued, requests).map { fresh -> requests.indexOfFirst { it === fresh } })
    }
    @Test fun unknownFavoriteCannotBypassBlacklistAndPausedUncertainWritesNeedReadback() {
        val unknown = ApiPost(1, null, null, emptyList(), favorited = true, favoriteStateKnown = false, tags = mapOf("general" to listOf("gore")))
        assertFalse(unknown.hasConfirmedFavorite())
        assertEquals(listOf("gore"), VisibilityOptions().deniers(unknown, listOf("gore")))
        assertTrue(unknown.copy(favoriteStateKnown = true).hasConfirmedFavorite())
        val task = TaskRecord(identityId = "a", ownerHost = "https://example.invalid", ownerUsername = "reader", action = TaskAction.FAVORITE,
            postId = 1, createdAt = 0, batchId = "batch", status = TaskStatus.PAUSED, remoteAttempted = true)
        assertTrue(task.needsReconciliation)
        assertFalse(task.copy(remoteApplied = true).needsReconciliation)
    }
}
