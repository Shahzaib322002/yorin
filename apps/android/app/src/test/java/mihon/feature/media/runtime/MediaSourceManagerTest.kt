package mihon.feature.media.runtime

import io.kotest.assertions.throwables.shouldThrow
import io.kotest.matchers.shouldBe
import io.kotest.matchers.string.shouldContain
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Test
import shiori.domain.media.model.MediaSourceRepo
import shiori.domain.media.model.MediaSources
import shiori.domain.media.repository.MediaSourceRepoRepository
import java.io.File
import java.io.IOException

class MediaSourceManagerTest {

    private val repoUrl = "https://repo.test/dist/media.json"
    private val zangetsuUrl = "https://raw.githubusercontent.com/example/providers/main/index.json"
    private val mediaJsonText = File(MediaTestSupport.root, "media.json").readText()
    private val testmedia = File(MediaTestSupport.root, "en.testmedia/source.js").readBytes()
    private val othermedia = File(MediaTestSupport.root, "en.testmedia/source.js").readBytes()
    private val zangetsuTestmedia = File(MediaTestSupport.root, "zangetsu/testmedia.js").readBytes()

    private fun zangetsuIndex(version: String) = """
        {
          "name": "Zangetsu Providers",
          "sources": [
            { "id": "testmedia", "name": "Test Media", "version": "$version", "type": "anime", "lang": "en",
              "file": "providers/testmedia.js", "logo": "icons/testmedia.png", "nsfw": false }
          ]
        }
    """.trimIndent()

    private val files = mutableMapOf<String, ByteArray>()
    private val fetched = mutableListOf<String>()
    private val fetcher = MediaRepoFetcher { url ->
        synchronized(fetched) { fetched += url }
        files[url] ?: throw IOException("HTTP 404 $url")
    }
    private val directory = kotlin.io.path.createTempDirectory("media-sources").toFile()
    private val repos = MemoryRepos()
    private val managers = mutableListOf<MediaSourceManager>()

    init {
        files[repoUrl] = mediaJsonText.toByteArray()
        files["https://repo.test/dist/en.testmedia.js"] = testmedia
        files["https://repo.test/dist/en.othermedia.js"] = othermedia
        files[zangetsuUrl] = zangetsuIndex("1.2.2").toByteArray()
        files["https://raw.githubusercontent.com/example/providers/main/providers/testmedia.js"] = zangetsuTestmedia
    }

    @AfterEach
    fun cleanUp() {
        managers.forEach { manager -> manager.installed.value?.values?.forEach { it.host.close() } }
        directory.deleteRecursively()
    }

    private fun manager() = MediaSourceManager(
        directory = directory,
        repos = repos,
        fetcher = fetcher,
        environment = MediaTestSupport.environment(OkHttpClient()),
        prelude = { MediaTestSupport.prelude },
        settings = { InMemoryMediaSettingsStore() },
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Default),
        autoLoad = false,
    ).also {
        managers += it
        runBlocking { it.start() }
    }

    // Formats

    @Test
    fun `reads our media json strictly`() {
        val index = MediaRepoParser.parse(repoUrl, mediaJsonText)
        index.format shouldBe MediaRepoFormat.SHIORI
        index.entries.map { it.key } shouldBe listOf("othermedia", "testmedia")
        val entry = index.entries.first { it.key == "testmedia" }
        entry.scriptUrl shouldBe "https://repo.test/dist/en.testmedia.js"
        entry.iconUrl shouldBe "https://repo.test/dist/icon/en.testmedia.png"
        entry.sha256 shouldBe MediaPrelude.sha256(testmedia)
        entry.verified shouldBe true
        entry.versionCode shouldBe 1
        entry.version shouldBe "1.0"
        entry.sourceId shouldBe MediaSources.sourceId("$repoUrl|testmedia")
        entry.sourceId shouldBe mediaSourceId(repoUrl, "testmedia")
        // Stable: the same repo and id always give the same id; another repo gives another
        mediaSourceId(repoUrl, "testmedia") shouldBe entry.sourceId
        (mediaSourceId("https://other.test/media.json", "testmedia") == entry.sourceId) shouldBe false
    }

    @Test
    fun `reads a Zangetsu repo with relative paths as unverified`() {
        val index = MediaRepoParser.parse(zangetsuUrl, zangetsuIndex("1.2.2"))
        index.format shouldBe MediaRepoFormat.ZANGETSU
        index.name shouldBe "Zangetsu Providers"
        val entry = index.entries.single()
        entry.scriptUrl shouldBe "https://raw.githubusercontent.com/example/providers/main/providers/testmedia.js"
        entry.iconUrl shouldBe "https://raw.githubusercontent.com/example/providers/main/icons/testmedia.png"
        entry.sha256 shouldBe null
        entry.verified shouldBe false
        entry.version shouldBe "1.2.2"
    }

    @Test
    fun `tells formats apart and refuses anything else`() {
        MediaRepoParser.detect(mediaJsonText) shouldBe MediaRepoFormat.SHIORI
        MediaRepoParser.detect(zangetsuIndex("1.0.0")) shouldBe MediaRepoFormat.ZANGETSU
        // The manga index.json is an array without kind: "media"
        shouldThrow<MediaRepoFormatException> {
            MediaRepoParser.parse(
                repoUrl,
                """[{"name":"MangaDex","pkg":"all.mangadex","file":"all.mangadex.js","sha256":"00"}]""",
            )
        }.message!! shouldContain "manga"
        shouldThrow<MediaRepoFormatException> { MediaRepoParser.parse(repoUrl, "<html>") }
        shouldThrow<MediaRepoFormatException> { MediaRepoParser.parse(repoUrl, """{"name":"x"}""") }
        shouldThrow<MediaRepoFormatException> {
            MediaRepoParser.parse(repoUrl, """[{"kind":"media","id":"x","name":"X","file":"x.js"}]""")
        }.message!! shouldContain "sha256"
    }

    @Test
    fun `compares versions as semver`() {
        MediaVersion.compare("1.2.10", "1.2.9") shouldBe 1
        MediaVersion.compare("1.10", "1.9.9") shouldBe 1
        MediaVersion.compare("v2.0.0", "2.0") shouldBe 0
        MediaVersion.compare("1.0.0-beta.2", "1.0.0") shouldBe -1
        MediaVersion.compare("1.0.0-beta.10", "1.0.0-beta.2") shouldBe 1
        MediaVersion.compare("1.0.0+build.5", "1.0.0") shouldBe 0
    }

    // Repositories

    @Test
    fun `starts with no repository`() {
        manager().repositories.value shouldBe emptyList()
    }

    @Test
    fun `adds several repositories and lists what they offer`() {
        val manager = manager()
        runBlocking {
            manager.addRepository(repoUrl).format shouldBe MediaRepoFormat.SHIORI
            manager.addRepository(zangetsuUrl).format shouldBe MediaRepoFormat.ZANGETSU
            repos.getAll().associate { it.url to it.kind } shouldBe
                mapOf(repoUrl to "shiori", zangetsuUrl to "zangetsu")
            manager.refresh()
            val available = manager.available.first()
            available.size shouldBe 3
            // The same id in two repos gives two sources
            available.filter { it.key == "testmedia" }.map { it.sourceId }.toSet().size shouldBe 2
            manager.repositoryErrors.value shouldBe emptyMap()
        }
    }

    @Test
    fun `a failing repository reports and keeps its last index`() {
        val manager = manager()
        runBlocking {
            manager.addRepository(repoUrl)
            files.remove(repoUrl)
            manager.refresh()
            manager.repositoryErrors.value.keys shouldBe setOf(repoUrl)
            manager.available.first().size shouldBe 2
        }
    }

    // Sources

    @Test
    fun `installs, reloads and removes a verified source`() {
        val manager = manager()
        val entry = runBlocking { manager.addRepository(repoUrl) }.entries.first { it.key == "testmedia" }
        val installed = runBlocking { manager.install(entry) }
        installed.verified shouldBe true
        installed.host.name shouldBe "Test Media"
        manager.source(entry.sourceId) shouldBe installed.host
        File(directory, "sources/${entry.sourceId}/source.js").readBytes().contentEquals(testmedia) shouldBe true

        // A fresh manager loads it from disk
        val again = manager()
        again.installed.value!!.keys shouldBe setOf(entry.sourceId)
        again.installed.value!![entry.sourceId]!!.host.description.format shouldBe "sdk"

        runBlocking { manager.uninstall(entry.sourceId) }
        manager.installed.value!!.isEmpty() shouldBe true
        File(directory, "sources/${entry.sourceId}").exists() shouldBe false
    }

    @Test
    fun `refuses a script whose sha256 does not match and writes nothing`() {
        val manager = manager()
        val entry = runBlocking { manager.addRepository(repoUrl) }.entries.first { it.key == "testmedia" }
        files["https://repo.test/dist/en.testmedia.js"] = testmedia + "\n// tampered".toByteArray()
        shouldThrow<MediaChecksumException> { runBlocking { manager.install(entry) } }.expected shouldBe entry.sha256
        File(directory, "sources/${entry.sourceId}").exists() shouldBe false
        manager.installed.value!!.isEmpty() shouldBe true
    }

    @Test
    fun `a script changed on disk is reported as broken`() {
        val manager = manager()
        val entry = runBlocking { manager.addRepository(repoUrl) }.entries.first { it.key == "othermedia" }
        runBlocking { manager.install(entry) }
        File(directory, "sources/${entry.sourceId}/source.js").appendText("\n// changed")
        val again = manager()
        again.installed.value!!.isEmpty() shouldBe true
        again.broken.value[entry.sourceId]!!.name shouldBe "Other Media"
    }

    @Test
    fun `offers and installs updates`() {
        val manager = manager()
        val entry = runBlocking { manager.addRepository(repoUrl) }.entries.first { it.key == "testmedia" }
        runBlocking { manager.install(entry) }
        runBlocking { manager.updates.first() } shouldBe emptyList()
        files[repoUrl] =
            mediaJsonText.replace(
                "\"versionCode\": 1,\n    \"versionName\": \"1.0\",\n    \"lang\": \"en\",\n    \"nsfw\": false,\n    \"file\": \"en.testmedia.js\"",
                "\"versionCode\": 2,\n    \"versionName\": \"1.2\",\n    \"lang\": \"en\",\n    \"nsfw\": false,\n    \"file\": \"en.testmedia.js\"",
            ).toByteArray()
        runBlocking {
            manager.refresh()
            val updates = manager.updates.first()
            updates.map { it.key } shouldBe listOf("testmedia")
            val updated = manager.update(entry.sourceId, manager.available.first())!!
            updated.entry.versionCode shouldBe 2
            manager.updates.first() shouldBe emptyList()
        }
    }

    @Test
    fun `trusts a Zangetsu script on first use and refuses a silent change`() {
        val manager = manager()
        val entry = runBlocking { manager.addRepository(zangetsuUrl) }.entries.single()
        val installed = runBlocking { manager.install(entry) }
        installed.verified shouldBe false
        installed.sha256 shouldBe MediaPrelude.sha256(zangetsuTestmedia)
        installed.host.description.format shouldBe "zangetsu"

        val scriptUrl = entry.scriptUrl
        files[scriptUrl] = zangetsuTestmedia + "\n// swapped".toByteArray()
        shouldThrow<MediaChecksumException> { runBlocking { manager.install(entry) } }

        // A newer version may change the script
        files[zangetsuUrl] = zangetsuIndex("1.2.3").toByteArray()
        val newer = runBlocking {
            manager.refresh()
            manager.available.first()
        }.single()
        runBlocking { manager.updates.first() }.single().version shouldBe "1.2.3"
        runBlocking { manager.install(newer) }.entry.version shouldBe "1.2.3"
    }

    private class MemoryRepos : MediaSourceRepoRepository {
        private val map = linkedMapOf<String, MediaSourceRepo>()
        override suspend fun getAll() = synchronized(map) { map.values.sortedBy { it.name } }
        override suspend fun upsert(repo: MediaSourceRepo) = synchronized(map) { map[repo.url] = repo }
        override suspend fun insertIfAbsent(
            repo: MediaSourceRepo,
        ) = synchronized(map) {
            map.putIfAbsent(repo.url, repo)
            Unit
        }
        override suspend fun delete(url: String) = synchronized(map) {
            map.remove(url)
            Unit
        }
    }
}
