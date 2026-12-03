package yorin.account

/** The row keys of the sync contract, the same as the backup format and the iOS folder sync. */
object Keys {
    /** Movies have one unit. */
    const val MOVIE_UNIT = "ep:0:1"

    enum class Owner { MANGA, MEDIA }

    data class Item(val owner: Owner, val sourceId: Long, val url: String)

    fun manga(sourceId: Long, url: String) = "manga:$sourceId:$url"

    fun media(sourceId: Long, url: String) = "media:$sourceId:$url"

    fun parseItem(key: String): Item? {
        val owner = when (key.substringBefore(':', "")) {
            "manga" -> Owner.MANGA
            "media" -> Owner.MEDIA
            else -> return null
        }
        val rest = key.substringAfter(':')
        val source = rest.substringBefore(':', "").toLongOrNull() ?: return null
        if (!rest.contains(':')) return null
        return Item(owner, source, rest.substringAfter(':'))
    }

    fun chapter(url: String) = "ch:$url"

    /** `3`, `12.5`: no trailing `.0`. */
    fun number(n: Double): String =
        if (n % 1.0 == 0.0 && kotlin.math.abs(n) < 1e15) n.toLong().toString() else n.toString()

    /**
     * `ep:<season>:<number>`, shared by sub/dub and every URL of one episode. A season the source doesn't give is
     * season 1; an episode without a number has no key, since it can't be matched across devices.
     */
    fun episode(season: Double, episode: Double): String? {
        if (episode < 0 || !episode.isFinite()) return null
        val s = if (season >= 0 && season.isFinite()) kotlin.math.floor(season) else 1.0
        return "ep:${number(s)}:${number(episode)}"
    }

    /** `<kind>:<lowercased name>`. Android's media categories are shared by anime, movies and TV: kind `media`. */
    fun category(kind: String, name: String) = "$kind:${name.trim().lowercase()}"

    fun categoryKind(key: String) = key.substringBefore(':', "")

    fun categoryName(key: String) = key.substringAfter(':')

    /** The local key of a progress row. */
    fun progress(item: String, unit: String) = "$item\n$unit"

    fun splitProgress(key: String): Pair<String, String> = key.substringBefore('\n') to key.substringAfter('\n', "")
}
