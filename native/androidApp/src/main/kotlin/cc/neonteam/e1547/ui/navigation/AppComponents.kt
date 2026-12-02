package cc.neonteam.e1547.ui.navigation

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import cc.neonteam.e1547.AppError
import cc.neonteam.e1547.R

@Composable
fun AppIcon(resource: Int, description: String? = null, modifier: Modifier = Modifier) {
    Icon(painterResource(resource), contentDescription = description, modifier = modifier.size(24.dp))
}

@Composable
fun errorText(error: AppError): String = stringResource(when (error) {
    AppError.NETWORK -> R.string.error_network
    AppError.AUTHENTICATION -> R.string.error_authentication
    AppError.FORBIDDEN -> R.string.error_forbidden
    AppError.NOT_FOUND -> R.string.error_not_found
    AppError.RATE_LIMITED -> R.string.error_rate_limited
    AppError.VALIDATION -> R.string.error_validation
    AppError.CHALLENGE -> R.string.error_challenge
    AppError.SERVER -> R.string.error_server
    AppError.STORAGE -> R.string.error_storage
    AppError.INVALID_HOST -> R.string.error_host
    AppError.INVALID_HEADERS -> R.string.error_headers
    AppError.MISSING_CREDENTIALS -> R.string.error_credentials
    AppError.DUPLICATE_IDENTITY -> R.string.error_duplicate_account
    AppError.NO_COOKIES -> R.string.error_no_cookies
})

@Composable
fun ErrorNotice(error: AppError, onRetry: () -> Unit, onChallenge: () -> Unit, modifier: Modifier = Modifier) {
    Surface(modifier = modifier.fillMaxWidth(), color = MaterialTheme.colorScheme.errorContainer) {
        Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
            Text(errorText(error), style = MaterialTheme.typography.bodyMedium)
            TextButton(onClick = if (error == AppError.CHALLENGE) onChallenge else onRetry) {
                Text(stringResource(if (error == AppError.CHALLENGE) R.string.action_verify else R.string.action_retry))
            }
        }
    }
}
