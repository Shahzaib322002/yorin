package mihon.feature.jssources

import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalUriHandler
import tachiyomi.core.common.Constants
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource

/**
 * The "Find repositories" link under an empty state and under the repository lists: it opens the community page in
 * the browser and nothing else. The user still pastes a repository URL themselves.
 */
@Composable
fun FindRepositoriesButton() {
    val uriHandler = LocalUriHandler.current
    TextButton(onClick = { uriHandler.openUri(Constants.URL_REPOSITORY_HUB) }) {
        Text(stringResource(MR.strings.repo_find))
    }
}
