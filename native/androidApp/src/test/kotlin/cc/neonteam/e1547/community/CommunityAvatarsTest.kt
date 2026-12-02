package cc.neonteam.e1547.community

import cc.neonteam.e1547.feature.community.AvatarBook
import cc.neonteam.e1547.feature.community.AvatarState
import cc.neonteam.e1547.feature.community.CommunityAvatars
import e1547.api.ApiPost
import e1547.api.ApiUser
import org.junit.Assert.assertEquals
import org.junit.Test

class CommunityAvatarsTest {
    private fun user(id: Long, avatar: Long?, cropped: Boolean = false) =
        ApiUser(id, "user_$id", avatar, cropped, null, null, "", "Member", 0, 0, 0, 0, 0)
    private fun post(id: Long, vararg tags: String, deleted: Boolean = false, file: String? = "https://static.invalid/data/aa/$id.png") =
        ApiPost(id, "https://static.invalid/data/preview/$id.jpg".takeIf { file != null }, file, emptyList(),
            tags = mapOf("general" to tags.toList()), deleted = deleted)

    @Test fun aPageAsksOnceForEachAuthorItHasNotAlreadyAskedFor() {
        assertEquals(listOf(3L, 1L, 2L), CommunityAvatars.missingUsers(listOf(3, 1, 3, 2, 1), known = emptySet()))
        assertEquals("Authors known from an earlier page are not asked again",
            listOf(2L), CommunityAvatars.missingUsers(listOf(3, 1, 2), known = setOf(1, 3)))
        assertEquals(mapOf("search[id]" to "3,1,2"), CommunityAvatars.usersQuery(listOf(3, 1, 2)))
    }

    @Test fun avatarPostsArriveInOneHiddenInclusiveIdLookup() {
        val users = listOf(user(1, 10), user(2, null), user(3, 10), user(4, 40))
        assertEquals(listOf(10L, 40L), CommunityAvatars.avatarIds(users, known = emptySet()))
        assertEquals(listOf(40L), CommunityAvatars.avatarIds(users, known = setOf(10)))
        assertEquals("id:10,40 status:any", CommunityAvatars.postsQuery(listOf(10, 40)))
    }

    @Test fun anAvatarIsResolvedFromItsPostAndRespectsTheBlacklist() {
        val book = AvatarBook()
            .withUsers(listOf(1, 2, 3, 4, 5, 6, 7), listOf(user(1, 10), user(2, null), user(3, 30, cropped = true), user(4, 40), user(5, 50), user(6, 60), user(7, 70)))
            .withPosts(listOf(10, 30, 40, 50, 60), listOf(post(10, "cat"), post(30, "cat"), post(40, "dog"), post(50, "cat", deleted = true), post(60, "cat", file = null)))
        val rules = listOf("dog")
        assertEquals(AvatarState.Image("https://static.invalid/data/preview/10.jpg"), CommunityAvatars.resolve(1, book, rules))
        assertEquals("A cropped avatar is served beside the post's files",
            AvatarState.Image("https://static.invalid/data/avatars/3.jpg?t=30"), CommunityAvatars.resolve(3, book, rules))
        assertEquals(AvatarState.None, CommunityAvatars.resolve(2, book, rules))
        assertEquals("A blacklisted avatar post is not shown", AvatarState.None, CommunityAvatars.resolve(4, book, rules))
        assertEquals(AvatarState.None, CommunityAvatars.resolve(5, book, rules))
        assertEquals("A post without media has no avatar", AvatarState.None, CommunityAvatars.resolve(6, book, rules))
        assertEquals("The avatar post was not fetched yet", AvatarState.Loading, CommunityAvatars.resolve(7, book, rules))
        assertEquals("No avatar is shown before the blacklist is known", AvatarState.Loading, CommunityAvatars.resolve(1, book, null))
        assertEquals("The author was not fetched yet", AvatarState.Loading, CommunityAvatars.resolve(8, book, rules))
        assertEquals("An author the server did not return has no avatar",
            AvatarState.None, CommunityAvatars.resolve(9, book.withUsers(listOf(9), emptyList()), rules))
    }
}
