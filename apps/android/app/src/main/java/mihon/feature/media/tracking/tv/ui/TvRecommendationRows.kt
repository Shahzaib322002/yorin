package mihon.feature.media.tracking.tv.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import cafe.adriel.voyager.navigator.LocalNavigator
import kotlinx.coroutines.launch
import mihon.app.di.appGraph
import mihon.feature.media.discover.ui.DiscoverHeader
import mihon.feature.media.tracking.tv.TvRec
import mihon.feature.media.ui.MediaCarouselPoster
import mihon.feature.media.ui.detail.MediaDetailScreen
import shiori.domain.media.model.MediaSources
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource

/** A row of movie / show posters; tapping one opens its Stremio page (resolving a TMDB-only pick first). */
@Composable
fun TvRecRow(title: String, caption: String?, items: List<TvRec>) {
    if (items.isEmpty()) return
    val context = LocalContext.current
    val navigator = LocalNavigator.current
    val scope = rememberCoroutineScope()
    val recommendations = remember { context.appGraph.tvRecommendations }
    Column {
        DiscoverHeader(title = title, caption = caption)
        LazyRow(
            contentPadding = PaddingValues(horizontal = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            itemsIndexed(items, key = { index, rec -> "${rec.kind}:${rec.imdbId ?: rec.tmdbId ?: index}" }) { _, rec ->
                MediaCarouselPoster(
                    title = rec.title,
                    cover = rec.poster,
                    subtitle = rec.year?.toString(),
                    onClick = {
                        scope.launch {
                            val resolved = recommendations.withImdb(rec)
                            val url = resolved.stremioUrl ?: return@launch
                            navigator?.push(MediaDetailScreen(MediaSources.STREMIO_ID, url, rec.title, rec.poster))
                        }
                    },
                )
            }
        }
    }
}

/** Discover's "Recommended for you" from Trakt, shown only when logged in and Trakt has picks. */
@Composable
fun TvRecommendedForYou() {
    val context = LocalContext.current
    val trackers = remember { context.appGraph.tvTrackers }
    val recommendations = remember { context.appGraph.tvRecommendations }
    val items by produceState(emptyList<TvRec>(), trackers.traktAccount.isLoggedIn) {
        value = recommendations.recommendedForYou()
    }
    TvRecRow(
        stringResource(MR.strings.tv_recommended_for_you),
        stringResource(MR.strings.tv_recommended_from_trakt),
        items,
    )
}
