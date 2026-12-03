package mihon.feature.media.ui.detail

import dev.zacsweers.metro.AppScope
import dev.zacsweers.metro.Inject
import dev.zacsweers.metro.SingleIn
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withTimeoutOrNull
import mihon.feature.media.core.ShowRelation
import mihon.feature.media.runtime.MediaItem
import mihon.feature.media.runtime.MediaSourceManager
import mihon.feature.tracklibrary.TitleMatcher
import kotlin.math.abs

/** Finds a related AniList entry on the installed anime sources by its titles. */
@Inject
@SingleIn(AppScope::class)
class RelationFinder(private val manager: MediaSourceManager) {

    data class Match(val sourceId: Long, val item: MediaItem)

    /** The best strong title match across sources, preferring [preferredSourceId]; null when none is strong. */
    suspend fun find(relation: ShowRelation, preferredSourceId: Long?): Match? = coroutineScope {
        manager.start()
        val hosts = manager.installed.value.orEmpty().values.map { it.host }
            .filter { host -> host.info.type.isEmpty() || host.info.type.any { it.equals("anime", true) } }
            .sortedBy { if (it.id == preferredSourceId) 0 else 1 }
        val candidates = hosts.map { host ->
            async {
                val items = withTimeoutOrNull(SEARCH_TIMEOUT_MS) {
                    try {
                        host.search(relation.title)
                    } catch (e: CancellationException) {
                        throw e
                    } catch (_: Exception) {
                        emptyList()
                    }
                }.orEmpty()
                items.take(10).map { Match(host.id, it) }
            }
        }.awaitAll().flatten()
        best(relation, candidates, preferredSourceId)
    }

    companion object {
        private const val SEARCH_TIMEOUT_MS = 12_000L

        fun best(relation: ShowRelation, candidates: List<Match>, preferredSourceId: Long?): Match? {
            val ours = listOfNotNull(relation.title, relation.altTitle)
            return candidates
                .filter { candidate ->
                    val year = candidate.item.year
                    relation.year == null || year == null || abs(year - relation.year) <= 1
                }
                .map { it to TitleMatcher.score(ours, listOfNotNull(it.item.title, it.item.englishTitle)) }
                .filter { (_, score) -> TitleMatcher.isStrong(score) }
                .maxWithOrNull(compareBy({ it.second }, { if (it.first.sourceId == preferredSourceId) 1 else 0 }))
                ?.first
        }
    }
}
