package mihon.feature.media.ui.extensions

import io.kotest.matchers.shouldBe
import mihon.feature.media.runtime.MediaRepoEntry
import mihon.feature.media.runtime.MediaRepoFormat
import org.junit.jupiter.api.Test
import shiori.domain.media.model.MediaSourceRepo

class MediaExtensionsModelTest {

    private val ours = "https://example.com/media.json"
    private val theirs = "https://example.org/zangetsu/index.json"

    private fun entry(
        key: String,
        version: String = "1.0.0",
        repo: String = ours,
        lang: String = "en",
        code: Int? = 1,
        name: String = key,
    ) = MediaRepoEntry(
        repoUrl = repo,
        key = key,
        name = name,
        lang = lang,
        type = listOf("anime"),
        version = version,
        versionCode = if (repo == ours) code else null,
        scriptUrl = "$repo/$key.js",
        sha256 = if (repo == ours) "x" else null,
        format = if (repo == ours) MediaRepoFormat.SHIORI else MediaRepoFormat.ZANGETSU,
    )

    @Test
    fun `sections split updates, installed and available by language`() {
        val testmedia1 = entry("testmedia", "1.0.0", code = 1, name = "TestMedia")
        val testmedia2 = entry("testmedia", "1.1.0", code = 2, name = "TestMedia")
        val samplea = entry("samplea", name = "SampleA")
        val cube = entry("samplecube", lang = "pl", name = "SampleCube")
        val multi = entry("mix", lang = "multi", repo = theirs, name = "Mix")

        val sections = MediaExtensionSections.build(
            available = listOf(testmedia1, testmedia2, samplea, cube, multi),
            installed = mapOf(testmedia1.sourceId to testmedia1, samplea.sourceId to samplea),
        )

        sections.updates shouldBe listOf(testmedia2)
        sections.installed shouldBe listOf(samplea)
        sections.available.map { it.first } shouldBe listOf("multi", "pl")
        sections.available.flatMap { it.second } shouldBe listOf(multi, cube)
    }

    @Test
    fun `the search filters every section by name`() {
        val a = entry("a", name = "TestMedia")
        val b = entry("b", name = "SampleCube")
        val sections = MediaExtensionSections.build(listOf(a, b), mapOf(a.sourceId to a), query = "cube")
        sections.installed shouldBe emptyList()
        sections.available.flatMap { it.second } shouldBe listOf(b)
    }

    @Test
    fun `installed sources group ours first, then each repository by name`() {
        val repos = listOf(
            MediaSourceRepo(ours, "Shiori", "shiori", null),
            MediaSourceRepo(theirs, "Example providers", "zangetsu", null),
        )
        val items =
            listOf(
                entry("z", repo = theirs),
                entry("b"),
                entry("a"),
                entry("q", repo = "https://other.net/repo/media.json"),
            )
        val groups = MediaSourceGroups.group(items, repos, "Our sources", { it }, ourRepo = ours)
        groups.map { it.title } shouldBe listOf("Our sources", "Example providers", "other.net/repo")
        groups.first().sources.map { it.key } shouldBe listOf("a", "b")
    }

    @Test
    fun `repository urls are normalised and checked`() {
        MediaRepoInput.normalize("example.com/media.json") shouldBe "https://example.com/media.json"
        MediaRepoInput.normalize(" https://raw.githubusercontent.com/a/b/repo/media.json ") shouldBe
            "https://raw.githubusercontent.com/a/b/repo/media.json"
        MediaRepoInput.normalize("https://github.com/example/providers/blob/main/index.json") shouldBe
            "https://raw.githubusercontent.com/example/providers/main/index.json"
        MediaRepoInput.normalize("not a url") shouldBe null
        MediaRepoInput.normalize("localhost") shouldBe null
        MediaRepoInput.normalize("") shouldBe null
    }

    @Test
    fun `adding an existing or invalid repository is refused`() {
        val existing = listOf("https://example.com/media.json")
        MediaRepoInput.check("example.com/media.json/", existing) shouldBe MediaRepoInput.Result.Duplicate
        MediaRepoInput.check("ftp://x", existing) shouldBe MediaRepoInput.Result.Invalid
        MediaRepoInput.check("https://new.org/index.json", existing) shouldBe
            MediaRepoInput.Result.Valid("https://new.org/index.json")
    }

    @Test
    fun `the format label follows the repository kind`() {
        MediaExtensionsViewModel.formatLabel(MediaRepoFormat.ZANGETSU) shouldBe
            tachiyomi.i18n.MR.strings.media_repo_format_zangetsu
        MediaExtensionsViewModel.formatLabel(null) shouldBe tachiyomi.i18n.MR.strings.media_repo_format_shiori
    }
}
