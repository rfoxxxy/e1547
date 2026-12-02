package cc.neonteam.e1547.feature.tags

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import cc.neonteam.e1547.R

@Composable
fun tagCategoryName(category: Int?): String = stringResource(when (category) {
    0 -> R.string.tag_general
    1 -> R.string.tag_artist
    2 -> R.string.tag_contributor
    3 -> R.string.tag_copyright
    4 -> R.string.tag_character
    5 -> R.string.tag_species
    6 -> R.string.tag_invalid
    7 -> R.string.tag_meta
    8 -> R.string.tag_lore
    else -> R.string.tags_unknown
})

/** The category's e621 color for the current theme brightness; grey like the reference when unknown. */
@Composable
fun tagCategoryColor(category: TagCategory?): Color {
    val dark = MaterialTheme.colorScheme.background.luminance() < 0.5f
    return category?.let { Color(it.argb(dark)) } ?: Color(0xFF9E9E9E)
}

/** The reference's 5 dp category stripe beside a tag suggestion or preview row. */
@Composable
fun TagCategoryStripe(category: TagCategory?, modifier: Modifier = Modifier) {
    Box(modifier.width(5.dp).height(40.dp).background(tagCategoryColor(category), RoundedCornerShape(2.dp)))
}
