import MediaCore
import Testing
@testable import Tachiyomi

/// Title matching for "Track your library": normalising, the token-set/token-sort score and its
/// number caps, alternative titles, and the queries searched. Values match the Android app.
struct TitleSimilarityTests {
    private func score(_ first: String, _ second: String) -> Int {
        TitleSimilarity.score(first, second)
    }

    // MARK: Pinned with Android

    @Test func pinnedExamplesMatchAndroid() {
        #expect(score("Kusuriya no Hitorigoto", "Kusuriya no Hitorigoto Maomao") == 93)
        // The same pair, found only through an alternative title: 93 × 0.95.
        #expect(TitleSimilarity.score(
            title: "The Apothecary Diaries",
            alternatives: ["Kusuriya no Hitorigoto"],
            remoteTitle: "Maomao's Pharmacy",
            remoteAlternatives: ["Kusuriya no Hitorigoto Maomao"]
        ) == 88)
        // A sequel with a subtitle is shown but never bulk-confirmed.
        let ragnarok = score("Solo Leveling", "Solo Leveling: Ragnarok")
        #expect((74 ... 87).contains(ragnarok))
        #expect(ragnarok < TitleSimilarity.strongThreshold)
    }

    // MARK: Normalising

    @Test func caseAccentsWidthAndPunctuationAreIgnored() {
        #expect(score("Kaguya-sama: Love Is War", "kaguya sama love is war") == 100)
        #expect(score("Pokémon Adventures", "Pokemon Adventures") == 100)
        #expect(score("Ｏｎｅ Ｐｉｅｃｅ", "One Piece") == 100)
        #expect(score("Dr. Stone", "Dr.STONE") == 100)
        #expect(score("Oshi no Ko", "[Oshi no Ko]") == 100)
        #expect(score("Hunter x Hunter", "Hunter × Hunter") == 100)
        #expect(score("Spy x Family", "SPY×FAMILY") == 100)
    }

    @Test func articlesAreDropped() {
        #expect(score("The Beginning After The End", "Beginning After the End") == 100)
        #expect(score("A Silent Voice", "Silent Voice") == 100)
        #expect(TitleSimilarity.tokens("The Tower of the Gods") == ["tower", "of", "gods"])
    }

    @Test func volumeWordsGoOnlyWithANumber() {
        #expect(TitleSimilarity.tokens("Tower of God Season 2 Vol 3") == ["tower", "of", "god", "2", "3"])
        #expect(TitleSimilarity.tokens("Season of Love") == ["season", "of", "love"])
    }

    @Test func romanisationVariantsMatch() {
        // Japanese long vowels written with macrons, doubled vowels or "ou"; the particle "wo".
        #expect(score("Shoujo Shuumatsu Ryokou", "Shōjo Shūmatsu Ryokō") == 100)
        #expect(score("Kimi wo Aishita", "Kimi o Aishita") == 100)
        // Korean: hyphens and spacing between syllables, one vowel spelt differently.
        #expect(score("Na Honjaman Level Up", "Na Honjaman Level-Up") == 100)
        #expect(score("Ga-ram", "Garam") == 100)
        #expect(score("Jeonjijeok Dokja Sijeom", "Jeonjijeok Dokja Sijum") >= TitleSimilarity.strongThreshold)
    }

    // MARK: Scoring

    @Test func subtitlesAndExtraWordsAreNotStrong() {
        #expect(score("Re:Zero", "Re:ZERO -Starting Life in Another World-") < TitleSimilarity.strongThreshold)
        #expect(score("Mushoku Tensei", "Mushoku Tensei: Jobless Reincarnation") < TitleSimilarity.strongThreshold)
        #expect(score("Monster", "Monster Musume no Iru Nichijou") < 70)
        #expect(score("Re:Zero", "Re:Monster") < 50)
        #expect(score("Naruto", "Bleach") < 30)
        #expect(score("", "Bleach") == 0)
    }

    @Test func numbersMustAgree() {
        #expect(score("Tower of God", "Tower of God Season 2") == TitleSimilarity.oneNumberCap)
        #expect(score("Tower of God Season 2", "Tower of God Season 3") == TitleSimilarity.bothNumbersCap)
        #expect(score("Mushoku Tensei II", "Mushoku Tensei 2nd Season") == 100)
        #expect(score("Kaiju No. 8", "Kaiju No 8") == 100)
        #expect(score("Tower of God Part 3", "Tower of God III") == 100)
    }

    @Test func anExactAlternativeTitleStays100() {
        let media = TrackerMedia(
            tracker: .aniList, id: 1, title: "Attack on Titan", cover: nil, format: nil, status: nil,
            chapters: nil, summary: nil, url: "", altTitles: ["Shingeki no Kyojin"]
        )
        #expect(LibraryMatch.rank([media], title: "Shingeki no Kyojin").best?.score == 100)
        #expect(LibraryMatch.rank([media], title: "Shingeki", alternatives: ["Attack on Titan"]).best?.score == 100)
    }

    @Test func ratiosMatchRapidfuzz() {
        #expect(TitleSimilarity.ratio("abcd", "abce") == 75)
        #expect(TitleSimilarity.tokenSetRatio(["fuzzy", "bear"], ["fuzzy", "bear", "was"]) == 100)
        #expect(TitleSimilarity.tokenSortRatio(["b", "a"], ["a", "b"]) == 100)
    }

    @Test func theStrongThresholdIs90() {
        let media = TrackerMedia(
            tracker: .aniList, id: 1, title: "T", cover: nil, format: nil, status: nil, chapters: nil,
            summary: nil, url: ""
        )
        #expect(ScoredMedia(media: media, score: 90).isStrong)
        #expect(!ScoredMedia(media: media, score: 89).isStrong)
    }

    // MARK: Queries

    @Test func theMainTitleDropsSubtitleAndTrailingParentheses() {
        #expect(TitleSimilarity.searchableMainTitle("Kaguya-sama: Love Is War (Official)") == "Kaguya-sama")
        #expect(TitleSimilarity.searchableMainTitle("Berserk (2016)") == "Berserk")
        #expect(TitleSimilarity.searchableMainTitle("Tower of God - Season 2") == "Tower of God")
    }

    @Test func descriptionsListAlternativeTitles() {
        let description = """
        A great story.

        Alternative Titles: Foo, Bar; Baz
        Associated Names:
        Qux
        Quux

        Author: Someone
        aka: Zed
        """
        #expect(TitleSimilarity.alternativeTitles(inDescription: description) == [
            "Foo",
            "Bar",
            "Baz",
            "Qux",
            "Quux",
            "Zed",
        ])
        #expect(TitleSimilarity.alternativeTitles(inDescription: nil).isEmpty)
    }

    @Test func queriesAreTitleThenMainTitleThenAlternatives() {
        let item = LibraryMatchItem(
            mangaID: 1,
            title: "Kaguya-sama: Love Is War",
            alternatives: ["kaguya sama love is war", "A1", "A2", "A3", "A4", "A5", "A6"]
        )
        #expect(item.queries == ["Kaguya-sama: Love Is War", "Kaguya-sama", "A1", "A2", "A3", "A4"])
        #expect(item.scoredAlternatives.count == LibraryMatchItem.alternativeLimit)
    }
}
