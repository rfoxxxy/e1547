package cc.neonteam.e1547.feature.posts

/** The note a pulled refresh of a post list leaves where its indicator was. */
enum class RefreshNote {
    UP_TO_DATE, FAILED;

    companion object {
        /** The reference keeps a completed refresh header with a note for 1400 ms. */
        const val VISIBLE_MILLIS = 1_400L

        /** The reference compares the first page of post ids before and after the refresh. */
        fun after(before: List<Long>?, after: List<Long>?, failed: Boolean): RefreshNote? = when {
            failed -> FAILED
            before != null && before == after -> UP_TO_DATE
            else -> null
        }
    }
}
