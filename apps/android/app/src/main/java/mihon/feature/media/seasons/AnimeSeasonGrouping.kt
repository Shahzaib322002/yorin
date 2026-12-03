package mihon.feature.media.seasons

import mihon.feature.media.ui.library.MediaLibraryEntry

/** A franchise card's season line: "Continue S2 · E5", "Start S2", "S2 · Watched". */
data class SeasonBadge(val label: String, val seen: Int, val total: Int) {
    enum class Kind { CONTINUE, START, WATCHED }

    val kind: Kind
        get() = when {
            total > 0 && seen >= total -> Kind.WATCHED
            seen == 0 -> Kind.START
            else -> Kind.CONTINUE
        }

    val nextEpisode: Int get() = seen + 1
}

/**
 * The anime library's "Group anime seasons" (docs/anime-seasons.md, section 5): one card per franchise, the season
 * watched last. Off by default; off changes nothing.
 */
object AnimeSeasonGrouping {

    /** [franchise] is the franchise's key (its smallest main-season AniList id); [label] the season's chip, "S2". */
    data class Membership(val franchise: Long, val label: String)

    /** Which franchise and season each library entry is, from the cached rows; [anilistIds] by media id. */
    suspend fun memberships(
        anilistIds: Map<Long, Long>,
        cached: suspend (Long) -> AnimeSeasonList?,
    ): Map<Long, Membership> = buildMap {
        anilistIds.forEach { (mediaId, id) ->
            val list = cached(id) ?: return@forEach
            val key = list.key ?: return@forEach
            val season = list.season(id) ?: return@forEach
            put(mediaId, Membership(key, season.label))
        }
    }

    /**
     * Collapses the members of each franchise into the one watched last (else added last) where the first member
     * stood; the others drop out. The card carries the summed new-episode count and its season badge.
     */
    fun group(entries: List<MediaLibraryEntry>, memberships: Map<Long, Membership>): List<MediaLibraryEntry> {
        val cards = entries.filter { it.media.id in memberships }
            .groupBy { memberships.getValue(it.media.id).franchise }
            .mapValues { (_, members) ->
                val lead = members.maxWith(
                    compareBy({ it.lastWatched }, { it.media.dateAdded }, { it.media.id }),
                )
                lead.copy(
                    newEpisodes = members.sumOf { it.newEpisodes },
                    groupedIds = members.map { it.media.id }.sorted(),
                    seasonBadge = SeasonBadge(memberships.getValue(lead.media.id).label, lead.seen, lead.total),
                )
            }
        val placed = mutableSetOf<Long>()
        return entries.mapNotNull { entry ->
            val membership = memberships[entry.media.id] ?: return@mapNotNull entry
            if (placed.add(membership.franchise)) cards[membership.franchise] else null
        }
    }
}
