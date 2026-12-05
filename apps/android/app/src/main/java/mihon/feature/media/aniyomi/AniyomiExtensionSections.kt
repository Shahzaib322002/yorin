package mihon.feature.media.aniyomi

/** The Anime extensions part of Extensions & Add-ons: Untrusted, Updates, Installed, and Available by language. */
data class AniyomiExtensionSections(
    val untrusted: List<AniyomiExtension.Untrusted> = emptyList(),
    val updates: List<AniyomiExtension.Available> = emptyList(),
    val installed: List<AniyomiExtension.Installed> = emptyList(),
    val available: List<Pair<String, List<AniyomiExtension.Available>>> = emptyList(),
    val broken: List<AniyomiExtensionManager.Broken> = emptyList(),
) {
    val isEmpty: Boolean
        get() = untrusted.isEmpty() && updates.isEmpty() && installed.isEmpty() && available.isEmpty() &&
            broken.isEmpty()

    companion object {
        fun build(
            available: Collection<List<AniyomiExtension.Available>>,
            installed: Collection<AniyomiExtension.Installed>,
            untrusted: Collection<AniyomiExtension.Untrusted>,
            broken: Collection<AniyomiExtensionManager.Broken>,
            query: String = "",
        ): AniyomiExtensionSections {
            val matches: (AniyomiExtension) -> Boolean = { query.isBlank() || it.name.contains(query.trim(), true) }
            val newest = available.flatten().filter { it.isSupported }.groupBy { it.pkgName }
                .mapValues { (_, listings) -> listings.maxWith(compareBy({ it.versionCode }, { it.libVersion })) }
            val byPkg = installed.associateBy { it.pkgName }
            val updates = byPkg.values.mapNotNull { current ->
                newest[current.pkgName]?.takeIf { it.isNewerThan(current) }
            }
            val updating = updates.map { it.pkgName }.toSet()
            val present = byPkg.keys + untrusted.map { it.pkgName } + broken.map { it.pkgName }
            return AniyomiExtensionSections(
                untrusted = untrusted.filter(matches).sortedBy { it.name.lowercase() },
                updates = updates.filter(matches).sortedBy { it.name.lowercase() },
                installed = byPkg.values.filter { it.pkgName !in updating }.filter(matches)
                    .sortedBy { it.name.lowercase() },
                available = newest.values.filter { it.pkgName !in present }.filter(matches)
                    .groupBy { it.lang.lowercase().ifBlank { "all" } }
                    .toList()
                    .sortedWith(compareBy({ it.first != "all" && it.first != "multi" }, { it.first }))
                    .map { (lang, list) -> lang to list.sortedBy { it.name.lowercase() } },
                broken = broken.filter { query.isBlank() || it.name.contains(query.trim(), true) },
            )
        }
    }
}
