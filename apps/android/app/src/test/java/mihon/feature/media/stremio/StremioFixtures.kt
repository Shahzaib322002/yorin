package mihon.feature.media.stremio

internal object StremioFixtures {
    fun text(name: String): String =
        requireNotNull(StremioFixtures::class.java.getResource("/stremio/$name")) { "missing fixture $name" }.readText()

    fun addon(
        manifest: String,
        url: String = "https://addon.example/manifest.json",
        enabled: Boolean = true,
        position: Long = 0,
    ) = InstalledAddon(url, url, StremioManifest.parse(manifest), enabled, position)

    fun manifest(
        id: String = "org.example",
        resources: String = "[\"stream\"]",
        types: String = "[\"movie\",\"series\"]",
        idPrefixes: String? = "[\"tt\"]",
        extra: String = "",
    ): String = """
        {"id":"$id","name":"$id","version":"1.0.0","resources":$resources,"types":$types
        ${idPrefixes?.let { ",\"idPrefixes\":$it" }.orEmpty()}$extra}
    """.trimIndent()
}
