package cc.neonteam.e1547.feature.posts

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import cc.neonteam.e1547.R
import cc.neonteam.e1547.ui.navigation.AppIcon
import e1547.api.ApiPost

@Composable
fun PostActions(post: ApiPost, busy: Boolean, guest: Boolean, onSignIn: () -> Unit, onFavorite: () -> Unit, onVote: (Int) -> Unit) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
        IconToggleButton(checked = post.vote == 1, onCheckedChange = { if (guest) onSignIn() else onVote(1) }, enabled = !busy) {
            AppIcon(R.drawable.ic_vote_up, stringResource(if (post.vote == 1) R.string.post_retract_vote else R.string.post_upvote))
        }
        Text(post.score.toString(), Modifier.padding(vertical = 14.dp), style = MaterialTheme.typography.labelLarge)
        IconToggleButton(checked = post.vote == -1, onCheckedChange = { if (guest) onSignIn() else onVote(-1) }, enabled = !busy) {
            AppIcon(R.drawable.ic_vote_down, stringResource(if (post.vote == -1) R.string.post_retract_vote else R.string.post_downvote))
        }
        IconToggleButton(checked = post.favorited, onCheckedChange = { if (guest) onSignIn() else onFavorite() }, enabled = !busy) {
            AppIcon(R.drawable.ic_favorite, stringResource(if (post.favorited) R.string.post_unfavorite else R.string.post_favorite))
        }
        Text(post.favoriteCount.toString(), Modifier.padding(vertical = 14.dp), style = MaterialTheme.typography.labelLarge)
        Box(Modifier.padding(top = 12.dp).size(24.dp)) { if (busy) CircularProgressIndicator(Modifier.fillMaxSize(), strokeWidth = 2.dp) }
    }
}
