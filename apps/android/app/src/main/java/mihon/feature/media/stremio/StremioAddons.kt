package mihon.feature.media.stremio

import java.security.MessageDigest

/**
 * An installed add-on. [key] is its row in `stremio_addon` (the manifest URL, or a placeholder for a configured
 * one); [url] the real manifest URL. The list order is the stream priority.
 */
data class InstalledAddon(
    val key: String,
    val url: String,
    val manifest: StremioManifest,
    val enabled: Boolean,
    val position: Long,
) {
    val name: String get() = manifest.name
    val builtIn: Boolean get() = StremioDefaults.isDefault(url)

    /** The configured URL went missing (restored from a backup without its secret): needs configuring again. */
    val needsSetup: Boolean get() = url.startsWith(StremioSecrets.SCHEME)
}

/** Which add-ons answer a request: enabled ones, in the user's order, whose manifest covers the type and id. */
object StremioSelection {

    fun answering(addons: List<InstalledAddon>, resource: String, type: String, id: String?): List<InstalledAddon> =
        addons.filter { it.enabled && !it.needsSetup && it.manifest.answers(resource, type, id) }
            .sortedBy { it.position }

    /** The add-on whose meta the show page uses: the first that answers. */
    fun metaAddon(addons: List<InstalledAddon>, type: String, id: String): InstalledAddon? =
        answering(addons, "meta", type, id).firstOrNull()

    /** Catalogs that can be Discover rows: no required extra (genre-only ones are reached through genre chips). */
    fun discoverCatalogs(addon: InstalledAddon): List<StremioCatalog> =
        addon.manifest.catalogs.filter { it.required().isEmpty() }

    /** Catalogs that take a search query. */
    fun searchCatalogs(addons: List<InstalledAddon>): List<Pair<InstalledAddon, StremioCatalog>> =
        addons.filter { it.enabled && !it.needsSetup && it.manifest.has("catalog") }
            .sortedBy { it.position }
            .flatMap { addon -> addon.manifest.catalogs.filter { it.searchable }.map { addon to it } }
}

/**
 * Configured add-on URLs often carry keys or account tokens in the path (`https://host/<config>/manifest.json`).
 * Those URLs live encrypted on the device; the database and backups get a placeholder `stremio-secret://host/hash`.
 */
object StremioSecrets {
    const val SCHEME = "stremio-secret://"

    private val TOKEN = Regex("[A-Za-z0-9_\\-%=.]{24,}")

    /**
     * Whether [manifestUrl] carries configuration: a query string, or a path segment that looks like a token, or any
     * path at all on an add-on that declares itself configurable.
     */
    fun isConfigured(manifestUrl: String, manifest: StremioManifest?): Boolean {
        val withoutScheme = manifestUrl.substringAfter("://")
        if ('?' in withoutScheme) return true
        val segments = withoutScheme.substringBefore('?').substringAfter('/', "").removeSuffix("manifest.json")
            .split('/').filter(String::isNotEmpty)
        if (segments.any { TOKEN.matches(it) }) return true
        return segments.isNotEmpty() && manifest?.configurable == true
    }

    /** The placeholder stored in place of [manifestUrl]. */
    fun placeholder(manifestUrl: String): String {
        val host = manifestUrl.substringAfter("://").substringBefore('/').substringBefore('?')
        val digest = MessageDigest.getInstance("SHA-256").digest(manifestUrl.toByteArray())
        return SCHEME + host + "/" + digest.take(8).joinToString("") { "%02x".format(it) }
    }

    /** The host a placeholder or URL points at, for display. */
    fun host(url: String): String = url.substringAfter("://").substringBefore('/').substringBefore('?')
}

/** Cinemeta and OpenSubtitles v3, seeded from a bundled manifest snapshot so they work offline at first launch. */
object StremioDefaults {
    const val CINEMETA = "https://v3-cinemeta.strem.io/manifest.json"
    const val OPENSUBTITLES = "https://opensubtitles-v3.strem.io/manifest.json"

    /** URL → asset path of its manifest snapshot. */
    val snapshots: List<Pair<String, String>> = listOf(
        CINEMETA to "stremio/cinemeta-manifest.json",
        OPENSUBTITLES to "stremio/opensubtitles-manifest.json",
    )

    fun isDefault(url: String): Boolean = snapshots.any { it.first == url }
}
