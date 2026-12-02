package cc.neonteam.e1547.posts

import cc.neonteam.e1547.feature.posts.PostFileState
import e1547.api.ApiPost
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PostFileStateTest {
    private fun post(file: String? = "https://static.invalid/1.jpg", deleted: Boolean = false, extension: String = "jpg", preview: String? = file) =
        ApiPost(1, preview, file, emptyList(), sampleUrl = preview, fileExtension = extension, deleted = deleted)

    @Test fun aTileShowsAnIconInsteadOfAStateWord() {
        assertEquals(PostFileState.DELETED, PostFileState.of(post(deleted = true), guest = false))
        assertEquals("Deleted wins over a missing file", PostFileState.DELETED, PostFileState.of(post(file = null, deleted = true), guest = true))
        assertEquals("Logged out, a missing file is locked behind sign-in", PostFileState.LOCKED, PostFileState.of(post(file = null), guest = true))
        assertEquals(PostFileState.HIDDEN, PostFileState.of(post(file = null), guest = false))
        assertEquals("A file without any displayable image is unavailable",
            PostFileState.HIDDEN, PostFileState.of(post(preview = null), guest = false))
        assertEquals(PostFileState.UNSUPPORTED, PostFileState.of(post(extension = "swf"), guest = false))
        assertEquals(PostFileState.UNSUPPORTED, PostFileState.of(post(extension = "SWF"), guest = true))
    }

    @Test fun aDisplayableFileHasNoIcon() {
        assertNull(PostFileState.of(post(), guest = true))
        assertNull(PostFileState.of(post(extension = "webm"), guest = false))
        assertNull("An unknown extension stays displayable", PostFileState.of(post(extension = ""), guest = false))
    }
}
