package mihon.feature.account

import android.content.Context
import cafe.adriel.voyager.navigator.Navigator
import eu.kanade.tachiyomi.ui.browse.source.globalsearch.GlobalSearchScreen
import eu.kanade.tachiyomi.ui.manga.MangaScreen
import mihon.app.di.appGraph
import mihon.feature.media.anilist.AniListAnimeProvider
import mihon.feature.media.ui.detail.MediaDetailScreen
import shiori.domain.media.model.MediaSources
import yorin.account.SharedItem

/**
 * Opens a recommended title (contract § Friends): on its own source when that is installed, else by external id
 * (AniList for anime, Cinemeta for movies and TV), else the search screen with its title.
 */
object RecommendationOpener {

    suspend fun open(context: Context, navigator: Navigator, kind: String, item: SharedItem) {
        val graph = context.appGraph
        val manga = graph.yorinAccount.mangaSource
        val sourceId = item.sourceId.toLongOrNull()
        if (kind == "manga") {
            if (sourceId != null && item.url.isNotEmpty() && graph.sourceManager.get(sourceId) != null) {
                val id = manga.title(sourceId, item.url)?.id
                    ?: manga.insert(sourceId, item.url, item.title.ifEmpty { item.url }, item.cover, null)
                navigator.push(MangaScreen(id, fromSource = true))
            } else {
                navigator.push(GlobalSearchScreen(item.title))
            }
            return
        }
        val installed = sourceId != null && item.url.isNotEmpty() && (
            sourceId == MediaSources.STREMIO_ID ||
                sourceId == MediaSources.ANILIST_ID ||
                graph.mediaSourceManager.installed.value?.containsKey(sourceId) == true
            )
        val anilist = item.externalIds["anilist"]?.toLongOrNull()
        val imdb = item.externalIds["imdb"]?.takeIf { it.startsWith("tt") }
        when {
            installed -> navigator.push(MediaDetailScreen(sourceId!!, item.url, item.title, item.cover))
            kind == "anime" && anilist != null -> navigator.push(
                MediaDetailScreen(MediaSources.ANILIST_ID, AniListAnimeProvider.url(anilist), item.title, item.cover),
            )
            (kind == "movie" || kind == "tv") && imdb != null -> navigator.push(
                MediaDetailScreen(
                    MediaSources.STREMIO_ID,
                    "${if (kind == "movie") "movie" else "series"}/$imdb",
                    item.title,
                    item.cover,
                ),
            )
            else -> navigator.push(GlobalSearchScreen(item.title))
        }
    }
}
