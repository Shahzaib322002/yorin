import Foundation
import MangaData
import MediaCore
import Testing
@testable import Tachiyomi

/// Ids for a CloudStream engine title from Cinemeta's search: kept for the session even when the title is not in the
/// library, stored on the entry only when it exists.
@MainActor
struct EngineTitleIDsTests {
    private func run(_ body: () async throws -> Void) async rethrows {
        let saved = EngineTitleIDs.searcher
        EngineTitleIDs.forgetSession()
        defer {
            EngineTitleIDs.searcher = saved
            EngineTitleIDs.forgetSession()
        }
        try await body()
    }

    @Test func unsavedTitleIsFoundOnceAndKeptForTheSession() async throws {
        let database = try AppDatabase.inMemory()
        var calls = 0
        var asked: (String, Int?, Bool)?
        await run {
            EngineTitleIDs.searcher = { name, year, movie in
                calls += 1
                asked = (name, year, movie)
                return .init(imdb: "tt16358384", tmdb: 153_312)
            }
            let first = await EngineTitleIDs.resolve(
                database: database, key: "series/cs3:x:abc", mediaID: nil, name: "Tulsa King", year: 2022, movie: false
            )
            let second = await EngineTitleIDs.resolve(
                database: database, key: "series/cs3:x:abc", mediaID: nil, name: "Tulsa King", year: 2022, movie: false
            )
            #expect(first == .init(imdb: "tt16358384", tmdb: 153_312))
            #expect(second == first)
        }
        #expect(calls == 1)
        #expect(asked?.0 == "Tulsa King")
        #expect(asked?.1 == 2022)
        #expect(asked?.2 == false)
    }

    @Test func aMissIsNotSearchedAgain() async throws {
        let database = try AppDatabase.inMemory()
        var calls = 0
        await run {
            EngineTitleIDs.searcher = { _, _, _ in
                calls += 1
                return nil
            }
            for _ in 0 ..< 2 {
                let found = await EngineTitleIDs.resolve(
                    database: database, key: "movie/cs3:x:y", mediaID: nil, name: "Nope", year: 2020, movie: true
                )
                #expect(found == nil)
            }
        }
        #expect(calls == 1)
    }

    @Test func savedTitleGetsTheIdsStoredAndItsOwnNameAndYear() async throws {
        let database = try AppDatabase.inMemory()
        let meta = StremioMeta(
            id: "cs3:x:abc",
            type: "series",
            name: "Tulsa King",
            releaseInfo: "2022",
            videos: [StremioVideo(id: "cs3:x:abc:1:1", title: "E1", season: 1, episode: 1)]
        )
        let target = MediaTarget(
            sourceID: MediaRecord.stremioSourceID,
            url: "series/cs3:x:abc",
            title: "Tulsa King",
            kind: .tv
        )
        let stored = try await StremioEntryStore.store(meta, target: target, database: database)
        let id = try #require(stored.media.id)
        var asked: (String, Int?)?
        await run {
            EngineTitleIDs.searcher = { name, year, _ in
                asked = (name, year)
                return .init(imdb: "tt16358384", tmdb: 153_312)
            }
            _ = await EngineTitleIDs.resolve(
                database: database, key: "series/cs3:x:abc", mediaID: id, name: nil, year: nil, movie: false
            )
        }
        #expect(asked?.0 == "Tulsa King")
        #expect(asked?.1 == 2022)
        let ids = try await database.externalIDs(mediaID: id)
        #expect(ids["imdb"] == "tt16358384")
        #expect(ids["tmdb"] == "153312")
    }

    @Test func logLineNamesTheSource() {
        #expect(EngineTitleIDs.logLine(title: "Tulsa King", year: 2022, imdb: "tt1", tmdb: nil, via: "cinemeta")
            == "STREAMLOOKUP ids for Tulsa King (2022): imdb=tt1 tmdb=none via cinemeta")
    }
}
