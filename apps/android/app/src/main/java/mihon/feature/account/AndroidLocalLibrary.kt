package mihon.feature.account

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import shiori.data.media.AccountMediaSource
import shiori.domain.media.model.MediaKind
import tachiyomi.data.account.AccountMangaSource
import yorin.account.Keys
import yorin.account.LocalChange
import yorin.account.LocalLibrary
import yorin.account.LocalRow
import yorin.account.SyncTable
import yorin.account.Target
import kotlin.time.Instant

/** This device's manga and media databases as sync rows. */
class AndroidLocalLibrary(
    private val manga: AccountMangaSource,
    private val media: AccountMediaSource,
) : LocalLibrary {

    override suspend fun snapshot(cloudKeys: Set<String>): List<LocalRow> {
        val cloudItems = cloudKeys.map { Keys.splitProgress(it).first }.toSet()
        val cloudUnits = cloudKeys.filter {
            '\n' in it
        }.groupBy({ Keys.splitProgress(it).first }, { Keys.splitProgress(it).second })
        val out = LinkedHashMap<Pair<SyncTable, String>, LocalRow>()
        fun add(row: LocalRow) {
            out.putIfAbsent(row.table to row.key, row)
        }
        mangaRows(cloudItems, cloudUnits).forEach(::add)
        mediaRows(cloudItems, cloudUnits).forEach(::add)
        categoryRows().forEach(::add)
        return out.values.toList()
    }

    private suspend fun mangaRows(cloudItems: Set<String>, cloudUnits: Map<String, List<String>>): List<LocalRow> {
        val titles = manga.titles().associateByTo(LinkedHashMap()) { Keys.manga(it.sourceId, it.url) }
        for (key in cloudItems) {
            val item = Keys.parseItem(key)?.takeIf { it.owner == Keys.Owner.MANGA } ?: continue
            if (key !in titles) manga.title(item.sourceId, item.url)?.let { titles[key] = it }
        }
        if (titles.isEmpty()) return emptyList()
        val categories = manga.titleCategories()
        val trackers = manga.trackerIds()
        val rows = mutableListOf<LocalRow>()
        val keyById = titles.entries.associate { it.value.id to it.key }
        for ((key, t) in titles) {
            val favorite = t.favoriteAt != null
            rows += LocalRow(
                table = SyncTable.LIBRARY,
                key = key,
                kind = "manga",
                data = libraryData(
                    title = t.title,
                    cover = t.cover,
                    sourceId = t.sourceId,
                    url = t.url,
                    favorite = favorite,
                    categories = if (favorite) {
                        categories[t.id].orEmpty().map {
                            Keys.category("manga", it)
                        }
                    } else {
                        emptyList()
                    },
                    externalIds = trackers[t.id].orEmpty(),
                    addedAt = t.favoriteAt?.toEpochMilliseconds() ?: 0,
                ),
                hint = t.favoriteAt?.toEpochMilliseconds() ?: 0,
                target = Target.Manga(t.id),
            )
        }
        val chapters = manga.progress().toMutableList()
        for ((item, units) in cloudUnits) {
            val id = titles[item]?.id ?: continue
            val urls = units.filter { it.startsWith("ch:") }.map { it.removePrefix("ch:") }
            if (urls.isNotEmpty()) chapters += manga.chapters(id, urls)
        }
        for (c in chapters) {
            val item = keyById[c.mangaId] ?: continue
            rows += LocalRow(
                table = SyncTable.PROGRESS,
                key = Keys.progress(item, Keys.chapter(c.url)),
                kind = null,
                data = buildJsonObject {
                    put("read", c.read)
                    put("last_page", c.lastPage)
                    put("chapter_number", c.number)
                    put("name", c.name)
                    c.readAt?.let { put("read_at", it.toEpochMilliseconds()) }
                },
                hint = c.readAt?.toEpochMilliseconds() ?: 0,
                target = Target.Chapter(c.id),
            )
        }
        return rows
    }

    private suspend fun mediaRows(cloudItems: Set<String>, cloudUnits: Map<String, List<String>>): List<LocalRow> {
        val titles = media.titles().associateByTo(LinkedHashMap()) { Keys.media(it.sourceId, it.url) }
        for (key in cloudItems) {
            val item = Keys.parseItem(key)?.takeIf { it.owner == Keys.Owner.MEDIA } ?: continue
            if (key !in titles) media.title(item.sourceId, item.url)?.let { titles[key] = it }
        }
        if (titles.isEmpty()) return emptyList()
        val categories = media.titleCategories()
        val ids = media.externalIds()
        val rows = mutableListOf<LocalRow>()
        val keyById = titles.entries.associate { it.value.id to it.key }
        for ((key, t) in titles) {
            rows += LocalRow(
                table = SyncTable.LIBRARY,
                key = key,
                kind = kindName(t.kind),
                data = libraryData(
                    title = t.title,
                    cover = t.cover,
                    sourceId = t.sourceId,
                    url = t.url,
                    favorite = t.favorite,
                    categories = if (t.favorite) {
                        categories[t.id].orEmpty().map {
                            Keys.category("media", it)
                        }
                    } else {
                        emptyList()
                    },
                    externalIds = ids[t.id].orEmpty(),
                    addedAt = t.dateAdded,
                ),
                hint = if (t.favorite) t.dateAdded else 0,
                target = Target.Media(t.id),
            )
        }
        val movies = titles.values.filter { it.kind == MediaKind.MOVIE.value }.map { it.id }.toSet()
        val episodes = media.episodes(titles.values.map { it.id })
        for ((mediaId, list) in episodes.groupBy { it.mediaId }) {
            val item = keyById[mediaId] ?: continue
            val movie = mediaId in movies
            val cloud = cloudUnits[item].orEmpty().toSet()
            val groups = list.groupBy { if (movie) Keys.MOVIE_UNIT else Keys.episode(it.season, it.number) }
            for ((unit, eps) in groups) {
                if (unit == null) continue
                val watched = eps.any { it.seen }
                // The position of the copy watched last (sub or dub), else the furthest.
                val lead = eps.maxWith(compareBy({ it.lastSeen ?: 0L }, { it.positionMs }))
                val seenAt = eps.maxOf { it.lastSeen ?: 0L }
                if (!watched && lead.positionMs == 0L && seenAt == 0L && unit !in cloud) continue
                rows += LocalRow(
                    table = SyncTable.PROGRESS,
                    key = Keys.progress(item, unit),
                    kind = null,
                    data = buildJsonObject {
                        put("watched", watched)
                        put("position_ms", lead.positionMs)
                        put("duration_ms", eps.maxOf { it.durationMs })
                        put("episode_number", if (movie) 1.0 else lead.number)
                        put(
                            "season",
                            if (movie) {
                                0
                            } else if (lead.season >= 0) {
                                lead.season.toLong()
                            } else {
                                1
                            },
                        )
                        put("name", lead.name)
                        seenAt.takeIf { it > 0 }?.let { put("seen_at", it) }
                    },
                    hint = seenAt,
                    // The copy watched last first: an incoming watch time goes to its history.
                    target = Target.Episodes(listOf(lead.id) + eps.map { it.id }.filter { it != lead.id }),
                )
            }
        }
        return rows
    }

    private suspend fun categoryRows(): List<LocalRow> {
        val mangaCategories = manga.categories().map {
            categoryRow("manga", it.name, it.order, Target.MangaCategory(it.id))
        }
        val mediaCategories = media.categories().map {
            categoryRow("media", it.name, it.order, Target.MediaCategory(it.id))
        }
        return mangaCategories + mediaCategories
    }

    private fun categoryRow(kind: String, name: String, order: Long, target: Target) = LocalRow(
        table = SyncTable.CATEGORIES,
        key = Keys.category(kind, name),
        kind = null,
        data = buildJsonObject {
            put("name", name)
            put("order", order)
            put("kind", kind)
        },
        hint = 0,
        target = target,
    )

    override suspend fun apply(changes: List<LocalChange>) {
        val (mangaChanges, mediaChanges) = changes.partition { it.isManga() }
        if (mangaChanges.isNotEmpty()) manga.transaction { mangaChanges.sortedBy(::order).forEach { applyManga(it) } }
        if (mediaChanges.isNotEmpty()) media.transaction { mediaChanges.sortedBy(::order).forEach { applyMedia(it) } }
    }

    private fun LocalChange.isManga(): Boolean = when (this) {
        is LocalChange.Library -> owner == Keys.Owner.MANGA
        is LocalChange.Chapter -> true
        is LocalChange.Episodes -> false
        is LocalChange.CreateCategory -> owner == Keys.Owner.MANGA
        is LocalChange.UpdateCategory -> owner == Keys.Owner.MANGA
        is LocalChange.DeleteCategory -> owner == Keys.Owner.MANGA
    }

    /** Categories first: titles are filed under them. */
    private fun order(change: LocalChange): Int = when (change) {
        is LocalChange.CreateCategory, is LocalChange.UpdateCategory, is LocalChange.DeleteCategory -> 0
        is LocalChange.Library -> 1
        else -> 2
    }

    private suspend fun AccountMangaSource.applyManga(change: LocalChange) {
        when (change) {
            is LocalChange.CreateCategory -> categoryId(change.name)
            // Manga category order is unique per position: only the name is taken.
            is LocalChange.UpdateCategory -> renameCategory(change.id, change.name)
            is LocalChange.DeleteCategory -> deleteCategory(change.id)
            is LocalChange.Library -> {
                val existing = title(change.sourceId, change.url)
                val id = existing?.id ?: if (change.favorite) {
                    insert(
                        change.sourceId,
                        change.url,
                        change.title.ifEmpty { change.url },
                        change.cover,
                        Instant.fromEpochMilliseconds(change.addedAt),
                    )
                } else {
                    return
                }
                when {
                    !change.favorite -> setFavorite(id, null)
                    existing?.favoriteAt == null -> setFavorite(id, Instant.fromEpochMilliseconds(change.addedAt))
                }
                fill(id, change.title, change.cover)
                change.categories?.let { names -> setCategories(id, names.map { categoryId(it) }) }
            }
            is LocalChange.Chapter -> {
                setChapter(change.id, change.read, change.lastPage?.toInt())
                change.readAt?.let { setReadAt(change.id, Instant.fromEpochMilliseconds(it)) }
            }
            else -> Unit
        }
    }

    private suspend fun AccountMediaSource.applyMedia(change: LocalChange) {
        when (change) {
            is LocalChange.CreateCategory -> {
                val id = categoryId(change.name)
                change.order?.let { updateCategory(id, change.name, it) }
            }
            is LocalChange.UpdateCategory -> updateCategory(change.id, change.name, change.order)
            is LocalChange.DeleteCategory -> deleteCategory(change.id)
            is LocalChange.Library -> {
                val existing = title(change.sourceId, change.url)
                val id = existing?.id ?: if (change.favorite) {
                    insert(
                        kindValue(change.kind),
                        change.sourceId,
                        change.url,
                        change.title.ifEmpty { change.url },
                        change.cover,
                        change.addedAt,
                    )
                } else {
                    return
                }
                setFavorite(id, change.favorite, change.addedAt)
                fill(id, change.title, change.cover)
                change.externalIds.filterKeys { it in EXTERNAL_IDS }.forEach { (provider, value) ->
                    if (value.isNotEmpty()) addExternalId(id, provider, value)
                }
                change.categories?.let { names -> setCategories(id, names.map { categoryId(it) }) }
            }
            is LocalChange.Episodes -> {
                change.ids.forEach { setEpisode(it, change.watched, change.positionMs, change.durationMs) }
                val first = change.ids.firstOrNull()
                val seenAt = change.seenAt
                if (seenAt != null && first != null) setLastSeen(first, seenAt)
            }
            else -> Unit
        }
    }

    companion object {
        private val EXTERNAL_IDS = setOf("anilist", "mal", "tmdb", "imdb")

        fun kindName(kind: Long): String = when (MediaKind.from(kind)) {
            MediaKind.ANIME -> "anime"
            MediaKind.MOVIE -> "movie"
            else -> "tv"
        }

        fun kindValue(kind: String?): Long = when (kind) {
            "anime" -> MediaKind.ANIME.value
            "movie" -> MediaKind.MOVIE.value
            else -> MediaKind.TV.value
        }

        fun libraryData(
            title: String,
            cover: String?,
            sourceId: Long,
            url: String,
            favorite: Boolean,
            categories: List<String>,
            externalIds: Map<String, String>,
            addedAt: Long,
        ): JsonObject = buildJsonObject {
            put("title", title)
            put("cover", cover)
            // A string: 64-bit source ids lose precision as JS and Swift numbers.
            put("source_id", sourceId.toString())
            put("url", url)
            put("favorite", favorite)
            put("categories", JsonArray(categories.distinct().map(::JsonPrimitive)))
            put("external_ids", JsonObject(externalIds.mapValues { JsonPrimitive(it.value) }))
            put("added_at", addedAt)
        }
    }
}
