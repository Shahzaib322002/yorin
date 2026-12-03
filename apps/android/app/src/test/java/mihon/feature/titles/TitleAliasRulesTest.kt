package mihon.feature.titles

import io.kotest.matchers.shouldBe
import mihon.feature.titles.TitleAliasRules.Candidate
import org.junit.jupiter.api.Test
import shiori.domain.media.model.TitleAlias

/** The test vectors of `docs/english-titles.md`, shared with the iOS and desktop apps. */
class TitleAliasRulesTest {

    @Test
    fun `normalises titles`() {
        TitleAliasRules.normalise("Kaguya-sama: Love Is War") shouldBe "kaguya sama love is war"
        TitleAliasRules.normalise("  ＯＮＥ　ＰＩＥＣＥ ") shouldBe "one piece"
        TitleAliasRules.normalise("Re:Zero kara Hajimeru Isekai Seikatsu") shouldBe
            "re zero kara hajimeru isekai seikatsu"
        TitleAliasRules.normalise("Pokémon") shouldBe "pokémon"
        TitleAliasRules.normalise("進撃の巨人") shouldBe "進撃の巨人"
    }

    @Test
    fun `matches only exact names of the same kind`() {
        val title = "Shingeki no Kyojin"
        val aot = Candidate(16498, TitleKind.ANIME, romaji = title, english = "Attack on Titan")
        TitleAliasRules.match(title, TitleKind.ANIME, listOf(aot))?.english shouldBe "Attack on Titan"

        val sequel = Candidate(
            20958,
            TitleKind.ANIME,
            romaji = "Shingeki no Kyojin Season 2",
            english = "Attack on Titan Season 2",
        )
        TitleAliasRules.match(title, TitleKind.ANIME, listOf(aot, sequel))?.english shouldBe "Attack on Titan"

        val remake = Candidate(2, TitleKind.ANIME, english = "AoT: Remake", synonyms = listOf("shingeki no kyojin"))
        val one = Candidate(1, TitleKind.ANIME, romaji = title, english = "Attack on Titan")
        TitleAliasRules.match(title, TitleKind.ANIME, listOf(one, remake)) shouldBe null

        val lostGirls = Candidate(
            3,
            TitleKind.ANIME,
            romaji = "Shingeki no Kyojin: Lost Girls",
            english = "Attack on Titan: Lost Girls",
        )
        TitleAliasRules.match(title, TitleKind.ANIME, listOf(lostGirls)) shouldBe null

        val manga = Candidate(4, TitleKind.MANGA, romaji = title, english = "Attack on Titan")
        TitleAliasRules.match(title, TitleKind.ANIME, listOf(manga)) shouldBe null

        val native = Candidate(5, TitleKind.ANIME, native = "進撃の巨人", english = "Attack on Titan")
        TitleAliasRules.match("進撃の巨人", TitleKind.ANIME, listOf(native))?.english shouldBe "Attack on Titan"
    }

    @Test
    fun `agreeing matches and a missing English title`() {
        val one = Candidate(1, TitleKind.ANIME, romaji = "Frieren", english = "Frieren: Beyond Journey's End")
        val two = Candidate(2, TitleKind.ANIME, english = "frieren beyond journey's end", synonyms = listOf("Frieren"))
        TitleAliasRules.match("Frieren", TitleKind.ANIME, listOf(one, two))?.id shouldBe 1L

        val blank = Candidate(9, TitleKind.ANIME, romaji = "Frieren", english = " ")
        TitleAliasRules.match("Frieren", TitleKind.ANIME, listOf(blank)) shouldBe TitleAliasRules.Match(9, null)
    }

    @Test
    fun `displays the English title only when it applies`() {
        val kaguya = "Kaguya-sama wa Kokurasetai"
        val english = "Kaguya-sama: Love Is War"
        TitleAliasRules.display(kaguya, TitleKind.MANGA, true, english) shouldBe english
        TitleAliasRules.display(kaguya, TitleKind.MANGA, false, english) shouldBe kaguya
        TitleAliasRules.display("One Piece", TitleKind.ANIME, true, "ONE PIECE") shouldBe "One Piece"
        TitleAliasRules.display("Frieren", TitleKind.ANIME, true, null) shouldBe "Frieren"
        TitleAliasRules.display("Dune", null, true, "Dune: Part One") shouldBe "Dune"

        TitleAliasRules.otherName(kaguya, TitleKind.MANGA, true, english) shouldBe kaguya
        TitleAliasRules.otherName(kaguya, TitleKind.MANGA, false, english) shouldBe english
        TitleAliasRules.otherName("One Piece", TitleKind.ANIME, true, "ONE PIECE") shouldBe null
    }

    @Test
    fun `refresh policy`() {
        val day = 24L * 3600 * 1000
        val now = 10 * day
        fun row(source: String, id: Long?, fetchedDay: Long) =
            TitleAlias("x", "manga", null, source, id, fetchedDay * day)

        TitleAliasRules.isDue(null, WantedSource.Search, now) shouldBe true
        TitleAliasRules.isDue(row("anilist", 5, 5), WantedSource.AniList(5), now) shouldBe false
        TitleAliasRules.isDue(row("anilist", 5, 3), WantedSource.AniList(5), now) shouldBe true
        TitleAliasRules.isDue(row("none", null, 9), WantedSource.AniList(7), now) shouldBe true
        TitleAliasRules.isDue(row("anilist", 5, 9), WantedSource.AniList(6), now) shouldBe true
        TitleAliasRules.isDue(row("search", 5, 9), WantedSource.Search, now) shouldBe false
        TitleAliasRules.isDue(row("none", null, 9), WantedSource.Search, now) shouldBe false
        TitleAliasRules.isDue(row("search", 5, 9), WantedSource.MyAnimeList(5), now) shouldBe true
    }

    @Test
    fun `the store shows cached English titles by kind`() {
        val state = TitleAliasState(
            englishOn = true,
            english = mapOf(TitleAliasState.key(TitleKind.MANGA, "Kaguya-sama wa Kokurasetai") to "Love Is War"),
        )
        state.display("Kaguya-sama wa Kokurasetai", TitleKind.MANGA) shouldBe "Love Is War"
        state.display("kaguya sama wa kokurasetai", TitleKind.MANGA) shouldBe "Love Is War"
        state.display("Kaguya-sama wa Kokurasetai", TitleKind.ANIME) shouldBe "Kaguya-sama wa Kokurasetai"
        state.display("Kaguya-sama wa Kokurasetai", null) shouldBe "Kaguya-sama wa Kokurasetai"
        state.copy(englishOn = false).display("Kaguya-sama wa Kokurasetai", TitleKind.MANGA) shouldBe
            "Kaguya-sama wa Kokurasetai"
        state.matches("Kaguya-sama wa Kokurasetai", TitleKind.MANGA, "love") shouldBe true
        state.matches("Kaguya-sama wa Kokurasetai", TitleKind.MANGA, "kokura") shouldBe true
        state.matches("Kaguya-sama wa Kokurasetai", TitleKind.MANGA, "titan") shouldBe false
    }
}
