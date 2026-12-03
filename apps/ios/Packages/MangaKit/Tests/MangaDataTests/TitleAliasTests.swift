import Foundation
import MangaCore
import Testing
@testable import MangaData

/// The English-titles rules, with the test vectors of `docs/english-titles.md`.
struct TitleAliasTests {
    typealias Rules = TitleAliasRules

    @Test func normalises() {
        #expect(Rules.normalise("Kaguya-sama: Love Is War") == "kaguya sama love is war")
        #expect(Rules.normalise("  ＯＮＥ　ＰＩＥＣＥ ") == "one piece")
        #expect(Rules.normalise("Re:Zero kara Hajimeru Isekai Seikatsu") == "re zero kara hajimeru isekai seikatsu")
        #expect(Rules.normalise("Pokémon") == "pokémon")
        #expect(Rules.normalise("進撃の巨人") == "進撃の巨人")
    }

    private func anime(
        _ id: Int64,
        romaji: String? = nil,
        native: String? = nil,
        english: String?,
        synonyms: [String] = [],
        kind: TitleKind = .anime
    ) -> Rules.Candidate {
        Rules.Candidate(id: id, kind: kind, romaji: romaji, native: native, english: english, synonyms: synonyms)
    }

    @Test func matchesOnlyExactNamesOfTheSameKind() {
        let title = "Shingeki no Kyojin"
        let aot = anime(16498, romaji: title, english: "Attack on Titan")
        #expect(Rules.match(title: title, kind: .anime, candidates: [aot])?.english == "Attack on Titan")
        let sequel = anime(20958, romaji: "Shingeki no Kyojin Season 2", english: "Attack on Titan Season 2")
        #expect(Rules.match(title: title, kind: .anime, candidates: [aot, sequel])?.english == "Attack on Titan")
        let remake = anime(2, english: "AoT: Remake", synonyms: ["shingeki no kyojin"])
        #expect(Rules.match(
            title: title,
            kind: .anime,
            candidates: [anime(1, romaji: title, english: "Attack on Titan"), remake]
        ) == nil)
        let lostGirls = anime(3, romaji: "Shingeki no Kyojin: Lost Girls", english: "Attack on Titan: Lost Girls")
        #expect(Rules.match(title: title, kind: .anime, candidates: [lostGirls]) == nil)
        let manga = anime(4, romaji: title, english: "Attack on Titan", kind: .manga)
        #expect(Rules.match(title: title, kind: .anime, candidates: [manga]) == nil)
        let native = anime(5, native: "進撃の巨人", english: "Attack on Titan")
        #expect(Rules.match(title: "進撃の巨人", kind: .anime, candidates: [native])?.english == "Attack on Titan")
    }

    @Test func agreeingMatchesAndMissingEnglish() {
        let one = anime(1, romaji: "Frieren", english: "Frieren: Beyond Journey's End")
        let two = anime(2, english: "frieren beyond journey's end", synonyms: ["Frieren"])
        #expect(Rules.match(title: "Frieren", kind: .anime, candidates: [one, two])?.id == 1)
        let none = Rules.match(title: "Frieren", kind: .anime, candidates: [anime(9, romaji: "Frieren", english: " ")])
        #expect(none?.id == 9)
        #expect(none?.english == nil)
    }

    @Test func displays() {
        let kaguya = "Kaguya-sama wa Kokurasetai"
        let english = "Kaguya-sama: Love Is War"
        #expect(Rules.display(title: kaguya, kind: .manga, englishOn: true, english: english) == english)
        #expect(Rules.display(title: kaguya, kind: .manga, englishOn: false, english: english) == kaguya)
        #expect(Rules.display(title: "One Piece", kind: .anime, englishOn: true, english: "ONE PIECE") == "One Piece")
        #expect(Rules.display(title: "Frieren", kind: .anime, englishOn: true, english: nil) == "Frieren")
        #expect(Rules.display(title: "Dune", kind: nil, englishOn: true, english: "Dune: Part One") == "Dune")
        #expect(Rules.otherName(title: kaguya, kind: .manga, englishOn: true, english: english) == kaguya)
        #expect(Rules.otherName(title: kaguya, kind: .manga, englishOn: false, english: english) == english)
        #expect(Rules.otherName(title: "One Piece", kind: .anime, englishOn: true, english: "ONE PIECE") == nil)
    }

    @Test func refreshPolicy() {
        let day: Millis = 24 * 3600 * 1000
        let now = 10 * day
        func row(_ source: TitleAliasSource, _ id: Int64?, day fetched: Millis) -> TitleAliasRecord {
            TitleAliasRecord(titleKey: "x", kind: .manga, english: nil, source: source, remoteID: id, fetchedAt: fetched * day)
        }
        #expect(Rules.isDue(nil, wanted: .search, now: now))
        #expect(!Rules.isDue(row(.aniList, 5, day: 5), wanted: .aniList(5), now: now))
        #expect(Rules.isDue(row(.aniList, 5, day: 3), wanted: .aniList(5), now: now))
        #expect(Rules.isDue(row(.none, nil, day: 9), wanted: .aniList(7), now: now))
        #expect(Rules.isDue(row(.aniList, 5, day: 9), wanted: .aniList(6), now: now))
        #expect(!Rules.isDue(row(.search, 5, day: 9), wanted: .search, now: now))
        #expect(!Rules.isDue(row(.none, nil, day: 9), wanted: .search, now: now))
        #expect(Rules.isDue(row(.search, 5, day: 9), wanted: .myAnimeList(5), now: now))
    }

    @Test func cacheAndSubjects() async throws {
        let database = try AppDatabase.inMemory()
        var manga = try await database.networkToLocalManga(SManga(url: "/m/1", title: "Kaguya-sama wa Kokurasetai"), source: 2)
        manga.favorite = true
        try await database.writer.write { [manga] db in try manga.update(db) }
        let subjects = try await database.titleAliasSubjects()
        #expect(subjects.map(\.key) == ["kaguya sama wa kokurasetai"])
        #expect(subjects.first?.wanted == .search)

        let row = TitleAliasRecord(
            titleKey: "kaguya sama wa kokurasetai", kind: .manga, english: "Kaguya-sama: Love Is War",
            source: .search, remoteID: 1, fetchedAt: 1
        )
        try await database.saveTitleAliases([row, TitleAliasRecord(
            titleKey: "frieren", kind: .anime, english: nil, source: .none, remoteID: nil, fetchedAt: 1
        )])
        #expect(try await database.titleAliases() == [row])
        #expect(try await database.titleAlias(key: "frieren", kind: .anime)?.source == TitleAliasSource.none)
    }
}
