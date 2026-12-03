package mihon.feature.account

import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.platform.LocalContext
import cafe.adriel.voyager.navigator.LocalNavigator
import cafe.adriel.voyager.navigator.currentOrThrow
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.tv.TvAccents
import mihon.feature.tv.TvItem
import mihon.feature.tv.TvRowData
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource
import yorin.account.Recommendation
import tachiyomi.presentation.core.util.collectAsState as collectPreference

/** TV Home's "From friends": titles friends recommended, newest first; empty when signed out. */
@Composable
fun rememberTvFriendsRow(): TvRowData {
    val context = LocalContext.current
    val navigator = LocalNavigator.currentOrThrow
    val scope = rememberCoroutineScope()
    val account = remember { context.appGraph.yorinAccount }
    val enabled by account.preferences.enabled.collectPreference()
    val state by account.state.collectAsState()
    val inbox by produceState(emptyList<Recommendation>(), enabled, state.userId) {
        value =
            if (enabled &&
                state.userId != null
            ) {
                runCatching { account.inbox() }.getOrDefault(emptyList())
            } else {
                emptyList()
            }
    }
    val items = inbox.map { r ->
        TvItem(
            key = "friend-rec:${r.id}",
            title = r.item.title,
            image = r.item.cover,
            meta = r.note.takeIf(String::isNotBlank),
            accent = when (r.kind) {
                "anime" -> TvAccents.Anime
                "movie" -> TvAccents.Movies
                "tv" -> TvAccents.Shows
                else -> null
            },
            onClick = {
                scope.launch {
                    if (!r.seen) runCatching { account.markSeen(r.id) }
                    RecommendationOpener.open(context, navigator, r.kind, r.item)
                }
            },
        )
    }
    return TvRowData("friends", stringResource(MR.strings.account_tv_from_friends), items)
}
