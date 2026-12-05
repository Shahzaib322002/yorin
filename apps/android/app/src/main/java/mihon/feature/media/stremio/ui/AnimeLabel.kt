package mihon.feature.media.stremio.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext
import mihon.app.di.appGraph
import mihon.feature.media.stremio.AnimeDetect
import mihon.feature.media.stremio.StremioMetaPreview
import tachiyomi.i18n.MR
import tachiyomi.presentation.core.i18n.stringResource

/**
 * Whether a Stremio card is anime (docs/stremio-anime-detect.md): the cached answer, and for cards whose genres say
 * Animation or aren't known (search results) a throttled detection in the background, so the label appears once
 * it is known.
 */
@Composable
fun rememberStremioAnime(item: StremioMetaPreview): Boolean {
    val context = LocalContext.current
    val detector = remember { context.appGraph.animeDetector }
    val title = remember(item.type, item.id) { AnimeDetect.title(item) }
    val anime by produceState(detector.knownAnime(title.imdbId), title.imdbId) {
        if (AnimeDetect.beforeLookup(title) != null) return@produceState
        value = detector.detectForCard(title) is AnimeDetect.Detection.Anime
    }
    return anime
}

/** "Anime" for a card that is anime, else null. */
@Composable
fun stremioAnimeLabel(item: StremioMetaPreview): String? {
    val anime = rememberStremioAnime(item)
    return stringResource(MR.strings.media_kind_anime).takeIf { anime }
}
