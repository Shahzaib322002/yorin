package mihon.feature.media.stremio

/** The Cinemeta-backed rows of Movies & TV Discover. */
enum class TvRow(val id: String, val type: String, val catalogId: String, val thisYear: Boolean = false) {
    POPULAR_MOVIES("popular_movies", "movie", "top"),
    POPULAR_SERIES("popular_series", "series", "top"),
    TOP_MOVIES("top_movies", "movie", "imdbRating"),
    TOP_SERIES("top_series", "series", "imdbRating"),
    NEW_MOVIES("new_movies", "movie", "year", thisYear = true),
    NEW_SERIES("new_series", "series", "year", thisYear = true),
}

/** A Discover row that shows one add-on catalog. */
data class TvCatalogRow(
    val id: String,
    val addon: InstalledAddon,
    val catalog: StremioCatalog,
    val extra: List<Pair<String, String>>,
    /** Set for the Cinemeta rows (their titles are ours); null for an add-on's own catalog. */
    val fixed: TvRow?,
)

/**
 * Builds Movies & TV Discover from the installed add-ons: the hero, Continue watching, Trakt's recommendations,
 * Cinemeta's popular, top
 * rated and new-this-year rows, genre capsules, then one row per other add-on catalog that needs no extra.
 * Ids: `featured`, `continue`, `recommended`, the [TvRow] ids, `genres`, `catalog:<manifest id>/<type>/<catalog id>`.
 */
object TvDiscoverRows {
    const val FEATURED = "featured"
    const val CONTINUE = "continue"

    /** Trakt's "Recommended for you"; empty (and so hidden) unless logged in to Trakt. */
    const val RECOMMENDED = "recommended"
    const val GENRES = "genres"
    const val CATALOG_PREFIX = "catalog:"
    const val CINEMETA_ID = "com.linvo.cinemeta"

    fun catalogRowId(manifestId: String, catalog: StremioCatalog) = "$CATALOG_PREFIX$manifestId/${catalog.key}"

    fun catalogRows(addons: List<InstalledAddon>, year: Int): List<TvCatalogRow> {
        val enabled = addons.filter {
            it.enabled && !it.needsSetup && it.manifest.has("catalog")
        }.sortedBy { it.position }
        val cinemeta = enabled.firstOrNull { it.manifest.id == CINEMETA_ID }
        val fixed = if (cinemeta == null) {
            emptyList()
        } else {
            TvRow.entries.mapNotNull { row ->
                val catalog = cinemeta.manifest.catalogs.firstOrNull { it.type == row.type && it.id == row.catalogId }
                    ?: return@mapNotNull null
                val extra = if (row.thisYear) listOf("genre" to year.toString()) else emptyList()
                if (catalog.required(extra.map { it.first }.toSet()).isNotEmpty()) return@mapNotNull null
                TvCatalogRow(row.id, cinemeta, catalog, extra, row)
            }
        }
        val others = enabled.filter { it !== cinemeta }.flatMap { addon ->
            StremioSelection.discoverCatalogs(addon).map { catalog ->
                TvCatalogRow(catalogRowId(addon.manifest.id, catalog), addon, catalog, emptyList(), null)
            }
        }
        return fixed + others
    }

    /** Every row id, in the default order. */
    fun available(catalogRows: List<TvCatalogRow>, hasGenres: Boolean): List<String> {
        val fixed = catalogRows.filter { it.fixed != null }.map { it.id }
        val others = catalogRows.filter { it.fixed == null }.map { it.id }
        return listOf(FEATURED, CONTINUE, RECOMMENDED) + fixed + listOfNotNull(GENRES.takeIf { hasGenres }) + others
    }

    /** Stored order first, then rows the user never placed, in the default order; gone rows drop out. */
    fun ordered(stored: List<String>, available: List<String>): List<String> {
        val known = stored.filter { it in available }.distinct().toMutableList()
        available.forEachIndexed { index, id ->
            if (id in known) return@forEachIndexed
            val before = available.take(index).lastOrNull { it in known }
            if (before == null) known.add(0, id) else known.add(known.indexOf(before) + 1, id)
        }
        return known
    }

    fun visible(stored: List<String>, hidden: Set<String>, available: List<String>) =
        ordered(stored, available).filter { it !in hidden }

    /** The genre list for the capsules: Cinemeta's popular movies genres, else the first catalog that has some. */
    fun genres(catalogRows: List<TvCatalogRow>): List<String> =
        (
            catalogRows.firstOrNull { it.fixed == TvRow.POPULAR_MOVIES }
                ?: catalogRows.firstOrNull { it.catalog.genres.isNotEmpty() }
            )
            ?.catalog?.genres.orEmpty()

    /** The same catalog of the other type (Popular movies ↔ Popular shows), for the grid's type switch. */
    fun sibling(addon: InstalledAddon, catalog: StremioCatalog): StremioCatalog? =
        addon.manifest.catalogs.firstOrNull {
            it.id == catalog.id && it.type != catalog.type &&
                it.type in setOf("movie", "series")
        }
}
