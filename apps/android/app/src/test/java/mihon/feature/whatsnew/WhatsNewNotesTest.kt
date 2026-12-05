package mihon.feature.whatsnew

import eu.kanade.tachiyomi.BuildConfig
import io.kotest.matchers.ints.shouldBeGreaterThanOrEqual
import io.kotest.matchers.shouldBe
import org.junit.jupiter.api.Test

/**
 * Every release needs a What's new entry: add one to `notesByVersion` (WhatsNewSheet.kt) for the release's
 * versionCode, or the update shows nothing. The newest entry may be ahead of the current versionCode (it is written
 * before the release bumps it) but never behind.
 */
class WhatsNewNotesTest {

    private val versions = notesByVersion.map { it.first }

    @Test
    fun `the current release has a What's new entry`() {
        versions.max() shouldBeGreaterThanOrEqual BuildConfig.VERSION_CODE
    }

    @Test
    fun `entries are unique, oldest first and never empty`() {
        versions shouldBe versions.distinct().sorted()
        notesByVersion.all { it.second.isNotEmpty() } shouldBe true
    }

    @Test
    fun `an update from 64 opens with the accounts showcase`() {
        whatsNewVersions(sinceVersion = 64, all = listOf(63, ACCOUNTS_SHOWCASE_VERSION)) shouldBe
            listOf(ACCOUNTS_SHOWCASE_VERSION)
        (ACCOUNTS_SHOWCASE_VERSION in versions) shouldBe true
    }

    @Test
    fun `an update from before accounts shows the TV release too`() {
        whatsNewVersions(sinceVersion = 62, all = listOf(58, 63, ACCOUNTS_SHOWCASE_VERSION)) shouldBe
            listOf(ACCOUNTS_SHOWCASE_VERSION, 63)
        shouldShowWhatsNew(seenVersion = 64, currentVersion = 65, onboarded = true) shouldBe true
    }

    @Test
    fun `an update from 65 shows the final app ID notes as a list`() {
        whatsNewVersions(sinceVersion = 65) shouldBe listOf(70, 69, 68, 67, 66)
        notesByVersion.first { it.first == 66 }.second.size shouldBe 4
    }

    @Test
    fun `an update from 66 shows only the first-launch fix`() {
        whatsNewVersions(sinceVersion = 66) shouldBe listOf(70, 69, 68, 67)
    }

    @Test
    fun `an update from 67 shows Find repositories and the closed beta`() {
        whatsNewVersions(sinceVersion = 67) shouldBe listOf(70, 69, 68)
        notesByVersion.first { it.first == 68 }.second.size shouldBe 3
    }

    @Test
    fun `an update from 68 shows torrent streaming, servers, hub, live results, search, seasons, subtitles, fixes`() {
        whatsNewVersions(sinceVersion = 68) shouldBe listOf(70, 69)
        notesByVersion.first { it.first == 69 }.second.size shouldBe 13
    }

    @Test
    fun `an update from 69 shows Aniyomi extensions, category layouts, Show in library and repository links`() {
        whatsNewVersions(sinceVersion = 69) shouldBe listOf(70)
        notesByVersion.first { it.first == 70 }.second.size shouldBe 5
    }
}
