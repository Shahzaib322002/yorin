package mihon.feature.media.aniyomi

import io.kotest.assertions.throwables.shouldThrow
import io.kotest.matchers.shouldBe
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.encodeToByteArray
import kotlinx.serialization.protobuf.ProtoBuf
import okio.Buffer
import okio.GzipSink
import okio.buffer
import org.junit.jupiter.api.Test

class AniyomiStoreReaderTest {

    private val base = "https://example.invalid/repo"

    private val legacyIndex = """
        [
          {"name": "Aniyomi: Sample", "pkg": "eu.kanade.tachiyomi.animeextension.en.sample", "apk": "sample-v14.3.apk",
           "lang": "en", "code": 3, "version": "14.3", "nsfw": 0,
           "sources": [{"name": "Sample", "lang": "en", "id": 4242, "baseUrl": "https://example.invalid"}]},
          {"name": "Aniyomi: Multi", "pkg": "eu.kanade.tachiyomi.animeextension.all.multi", "apk": "multi-v16.1.apk",
           "lang": "all", "code": 1, "version": "16.1", "nsfw": 1,
           "sources": [{"name": "Multi", "lang": "de", "id": 1, "baseUrl": ""},
                       {"name": "Multi", "lang": "fr", "id": 2, "baseUrl": ""}]}
        ]
    """.trimIndent()

    private val repoJson = """
        {"meta": {"name": "Sample repo", "shortName": "SR", "website": "https://example.invalid",
                  "signingKeyFingerprint": "abc123"}}
    """.trimIndent()

    private val mangaIndex = """
        [{"name": "Tachiyomi: Manga", "pkg": "eu.kanade.tachiyomi.extension.en.manga", "apk": "manga-v1.4.1.apk",
          "lang": "en", "code": 1, "version": "1.4.1", "nsfw": 0, "sources": []}]
    """.trimIndent()

    private fun reader(files: Map<String, ByteArray>) = AniyomiStoreReader(
        fetch = { url -> files[url] ?: throw IllegalStateException("404 $url") },
    )

    @Test
    fun `reads a legacy index min json with the signing key from repo json`() = runBlocking {
        val reader = reader(mapOf("$base/repo.json" to repoJson.toByteArray()))
        val store = reader.read("$base/index.min.json", legacyIndex.toByteArray())

        store.name shouldBe "Sample repo"
        store.signingKey shouldBe "abc123"
        store.indexUrl shouldBe "$base/repo.json"
        val extensions = store.extensions!!
        extensions.map { it.name } shouldBe listOf("Sample", "Multi")
        extensions[0].apkUrl shouldBe "$base/apk/sample-v14.3.apk"
        extensions[0].iconUrl shouldBe "$base/icon/eu.kanade.tachiyomi.animeextension.en.sample.png"
        extensions[0].libVersion shouldBe 14.0
        extensions[0].sources.single().id shouldBe 4242L
        extensions[1].isNsfw shouldBe true
        extensions[1].sources.map { it.lang } shouldBe listOf("de", "fr")
    }

    @Test
    fun `refreshing a stored repo json reads the index beside it`() = runBlocking {
        val reader = reader(
            mapOf(
                "$base/repo.json" to repoJson.toByteArray(),
                "$base/index.min.json" to legacyIndex.toByteArray(),
            ),
        )
        val store = reader.read("$base/repo.json")
        store.extensions!!.size shouldBe 2
    }

    @Test
    fun `reads a protobuf index pb, gzipped or not`() = runBlocking {
        val network = NetworkAnimeExtensionStore(
            name = "Proto repo",
            badgeLabel = "PR",
            signingKey = "def456",
            contact = NetworkAnimeExtensionStore.Contact(website = "https://example.invalid"),
            extensionList = NetworkAnimeExtensionStore.ExtensionList(
                listOf(
                    NetworkAnimeExtensionStore.Extension(
                        name = "Sample",
                        packageName = "eu.kanade.tachiyomi.animeextension.en.sample",
                        resources = NetworkAnimeExtensionStore.Resources(
                            apkUrl = "https://example.invalid/sample.apk",
                            iconUrl = "https://example.invalid/sample.png",
                        ),
                        extensionLib = "16",
                        versionCode = 7,
                        versionName = "16.7",
                        contentWarning = NetworkAnimeExtensionStore.ContentWarning.SAFE,
                        isTorrent = false,
                        sources = listOf(NetworkAnimeExtensionStore.Source(id = 99, name = "Sample", language = "en")),
                    ),
                ),
            ),
        )
        val bytes = ProtoBuf.encodeToByteArray(network)
        val gzipped = Buffer().also { buffer -> GzipSink(buffer).buffer().use { it.write(bytes) } }.readByteArray()

        listOf(bytes, gzipped).forEach { data ->
            val store = reader(emptyMap()).read("https://example.invalid/index.pb", data)
            store.name shouldBe "Proto repo"
            store.signingKey shouldBe "def456"
            store.isLegacy shouldBe false
            val extension = store.extensions!!.single()
            extension.versionCode shouldBe 7L
            extension.libVersion shouldBe 16.0
            extension.lang shouldBe "en"
            extension.sources.single().id shouldBe 99L
            extension.signingKey shouldBe "def456"
        }
    }

    @Test
    fun `follows an extension list url`() = runBlocking {
        val list = NetworkAnimeExtensionStore.ExtensionList(emptyList())
        val network = NetworkAnimeExtensionStore(
            name = "Split",
            badgeLabel = "S",
            signingKey = "k",
            contact = NetworkAnimeExtensionStore.Contact(website = ""),
            extensionListUrl = "https://example.invalid/extensions.pb",
        )
        val reader = reader(mapOf("https://example.invalid/extensions.pb" to ProtoBuf.encodeToByteArray(list)))
        reader.read("https://example.invalid/index.pb", ProtoBuf.encodeToByteArray(network)).extensions shouldBe
            emptyList()
    }

    @Test
    fun `refuses a manga index`() {
        val reader = reader(mapOf("$base/repo.json" to repoJson.toByteArray()))
        shouldThrow<AniyomiIndexException> {
            runBlocking { reader.read("$base/index.min.json", mangaIndex.toByteArray()) }
        }
    }

    @Test
    fun `a legacy index must be index min json`() {
        shouldThrow<AniyomiIndexException> {
            runBlocking { reader(emptyMap()).read("https://example.invalid/list.json", legacyIndex.toByteArray()) }
        }
    }

    @Test
    fun `github repository pages resolve to the repo branch index`() {
        GitHubRepoLinks.indexUrl("https://github.com/owner/name") shouldBe
            "https://raw.githubusercontent.com/owner/name/repo/index.min.json"
        GitHubRepoLinks.indexUrl("https://github.com/owner/name/tree/main") shouldBe
            "https://raw.githubusercontent.com/owner/name/main/index.min.json"
        GitHubRepoLinks.indexUrl("https://github.com/owner/name/blob/repo/index.min.json") shouldBe null
        GitHubRepoLinks.indexUrl("https://example.invalid/owner/name") shouldBe null
    }

    @Test
    fun `only supported lib versions load`() {
        AniyomiLibVersion.of(0, "14.3") shouldBe 14.0
        AniyomiLibVersion.of(16, "1.2") shouldBe 16.0
        AniyomiLibVersion.isSupported(14.0) shouldBe true
        AniyomiLibVersion.isSupported(16.0) shouldBe true
        AniyomiLibVersion.isSupported(17.0) shouldBe true
        AniyomiLibVersion.isSupported(13.0) shouldBe false
        AniyomiLibVersion.isSupported(15.0) shouldBe false
        AniyomiLibVersion.isSupported(18.0) shouldBe false
        AniyomiLibVersion.isSupported(null) shouldBe false
    }
}
