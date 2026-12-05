package mihon.feature.media.ui.detail

/** The show page's "Download…" choices, as manga's download menu offers them for chapters. */
enum class BulkDownload(val count: Int? = null) {
    NEXT_5(5),
    NEXT_10(10),
    UNWATCHED,
    ALL,
}

/** Which episodes a bulk download takes, and the episode list's multi-select; kept pure for tests. */
object EpisodeBulkDownloads {

    /**
     * The episodes [option] queues, in watching order (season, then number).
     * Episodes [has] (downloaded or on their way) are skipped, so "Next 5" always adds five new ones when there are.
     * "Next" starts where the user is: the episode in progress, else the one after the last watched.
     */
    fun pick(option: BulkDownload, episodes: List<EpisodeRow>, has: (EpisodeRow) -> Boolean): List<EpisodeRow> {
        val ordered = ordered(episodes)
        return when (option) {
            BulkDownload.NEXT_5, BulkDownload.NEXT_10 -> {
                ordered.drop(startIndex(ordered)).filter { !it.seen && !has(it) }.take(option.count!!)
            }
            BulkDownload.UNWATCHED -> ordered.filter { !it.seen && !has(it) }
            BulkDownload.ALL -> ordered.filterNot(has)
        }
    }

    private fun ordered(episodes: List<EpisodeRow>) = episodes.sortedWith(compareBy({ it.season }, { it.number }))

    private fun startIndex(episodes: List<EpisodeRow>): Int {
        val inProgress = episodes.indexOfFirst { !it.seen && it.positionMs > 0 }
        if (inProgress >= 0) return inProgress
        return episodes.indexOfLast { it.seen } + 1
    }

    /** [selected] with [url] added or taken out. */
    fun toggle(selected: Set<String>, url: String): Set<String> = if (url in
        selected
    ) {
        selected - url
    } else {
        selected + url
    }

    /** Every one of [shown] selected, or none when they all already are. */
    fun toggleAll(selected: Set<String>, shown: List<EpisodeRow>): Set<String> {
        val urls = shown.map { it.url }
        return if (selected.containsAll(urls)) selected - urls.toSet() else selected + urls
    }

    /** The selected episodes in watching order, whatever order they were tapped in; those [has] left out. */
    fun selected(selected: Set<String>, episodes: List<EpisodeRow>, has: (EpisodeRow) -> Boolean): List<EpisodeRow> =
        ordered(episodes).filter { it.url in selected && !has(it) }
}
