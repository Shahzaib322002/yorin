package eu.kanade.tachiyomi.data.updater

import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test
import tachiyomi.data.release.GitHubAsset
import tachiyomi.data.release.GithubRelease

class ShioriReleaseTest {

    @Test
    fun `reads the versionCode from the tag`() {
        ShioriRelease.versionCode("v0.21.3-40") shouldBe 40
        ShioriRelease.versionCode("v1.0.0-beta-112") shouldBe 112
        ShioriRelease.versionCode("v0.21.3") shouldBe null
        ShioriRelease.versionCode("0.21.3-40") shouldBe null
        ShioriRelease.versionCode("v0.21.3-41-plain") shouldBe 41
    }

    @Test
    fun `offers only a higher versionCode`() {
        ShioriRelease.isNewer("v0.21.3-40", installedVersionCode = 39) shouldBe true
        ShioriRelease.isNewer("v0.21.3-39", installedVersionCode = 39) shouldBe false
        ShioriRelease.isNewer("v0.22.0-38", installedVersionCode = 39) shouldBe false
        ShioriRelease.isNewer("v0.22.0", installedVersionCode = 39) shouldBe false
    }

    @Test
    fun `builds the tag and ignores the placeholder repo`() {
        ShioriRelease.tag("0.21.3", 40) shouldBe "v0.21.3-40"
        ShioriRelease.isConfigured("OWNER/REPO") shouldBe false
        ShioriRelease.isConfigured("yorinapp/yorin-android") shouldBe true
    }

    @Test
    fun `picks the newest published release carrying this build's APK`() {
        val releases = listOf(
            release("v0.21.3-43", "Yorin-arm64.apk", draft = true),
            release("v0.21.3-42", "Yorin-arm64.apk"),
            release("v0.21.3-41", "Yorin-Friends-arm64.apk", "Yorin-arm64.apk"),
            release("v0.21.3-39", "Yorin-Friends-arm64.apk"),
        )

        ShioriRelease.pick(releases, listOf("Yorin-Friends-arm64.apk"), 40)?.first?.version shouldBe "v0.21.3-41"
        ShioriRelease.pick(releases, listOf("Yorin-arm64.apk"), 40)?.first?.version shouldBe "v0.21.3-42"
        ShioriRelease.pick(releases, listOf("Yorin-Friends-arm64.apk"), 41) shouldBe null
    }

    @Test
    fun `32-bit devices take the armeabi-v7a APK, else the arm64 one of older releases`() {
        val v7 = ShioriRelease.assetNames(FRIENDS, listOf("armeabi-v7a", "armeabi"))
        v7 shouldBe listOf("Yorin-Friends-armeabi-v7a.apk", FRIENDS)
        ShioriRelease.assetNames(FRIENDS, listOf("arm64-v8a", "armeabi-v7a")) shouldBe listOf(FRIENDS)

        val releases = listOf(
            release("v0.21.3-41", FRIENDS),
            release("v0.21.3-42", FRIENDS, "Yorin-Friends-armeabi-v7a.apk"),
        )
        ShioriRelease.pick(releases, v7, 40)?.second?.name shouldBe "Yorin-Friends-armeabi-v7a.apk"
        ShioriRelease.pick(releases, v7, 40)?.first?.version shouldBe "v0.21.3-42"
        ShioriRelease.pick(releases.take(1), v7, 40)?.second?.name shouldBe FRIENDS
    }

    @Test
    fun `skipped releases keep their notes, newest first`() {
        val releases = listOf(
            release("v0.21.3-40", FRIENDS, info = "forty"),
            release("v0.21.3-41", FRIENDS, info = "forty-one"),
            release("v0.21.3-39", FRIENDS, info = "old"),
        )
        ShioriRelease.combinedNotes(releases, listOf(FRIENDS), 39) shouldBe
            "### v0.21.3-41\nforty-one\n\n### v0.21.3-40\nforty"
        ShioriRelease.combinedNotes(releases, listOf(FRIENDS), 40) shouldBe "forty-one"
    }

    private companion object {
        const val FRIENDS = "Yorin-Friends-arm64.apk"
    }

    private fun release(tag: String, vararg assets: String, draft: Boolean = false, info: String = "") = GithubRelease(
        version = tag,
        info = info,
        releaseLink = "",
        assets = assets.map { GitHubAsset(it, "https://example.com/$it") },
        draft = draft,
    )
}
