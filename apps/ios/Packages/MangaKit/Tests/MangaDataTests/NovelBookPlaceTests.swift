import Foundation
import GRDB
import Testing
@testable import MangaData

/// A downloaded book file takes its files-only entry's place: `contracts/fixtures/novels/download/replace-cases.json`
/// (read by Android and desktop too), once through the pure rules and once through an in-memory database.
struct NovelBookPlaceTests {
    private static func cases() throws -> [[String: Any]] {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 7 {
            url.deleteLastPathComponent()
        }
        let file = url.appendingPathComponent("contracts/fixtures/novels/download/replace-cases.json")
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        return try #require(json["cases"] as? [[String: Any]])
    }

    private static func int(_ value: Any?) -> Int64 {
        (value as? NSNumber)?.int64Value ?? 0
    }

    private static func entry(_ json: [String: Any]) -> NovelBookPlace.Entry {
        NovelBookPlace.Entry(
            id: int(json["id"]),
            sourceID: Int64(json["sourceId"] as? String ?? "") ?? 0,
            url: json["url"] as? String ?? "",
            downloaded: json["downloaded"] as? Bool ?? false,
            chapterCount: Int(int(json["chapterCount"])),
            favorite: json["favorite"] as? Bool ?? false,
            dateAdded: int(json["dateAdded"]),
            categories: (json["categories"] as? [Any] ?? []).map { int($0) },
            tracks: (json["tracks"] as? [[String: Any]] ?? []).map {
                NovelBookPlace.Track(tracker: Int(int($0["tracker"])), remoteID: int($0["remoteId"]))
            },
            details: json["details"] as? String
        )
    }

    /// The fields `expected.entries` pins, as one comparable value.
    private struct Outcome: Equatable, CustomStringConvertible {
        var id: Int64
        var favorite: Bool
        var dateAdded: Int64
        var categories: [Int64]
        var tracks: [NovelBookPlace.Track]
        var details: String?

        init(_ entry: NovelBookPlace.Entry) {
            id = entry.id
            favorite = entry.favorite
            dateAdded = entry.dateAdded
            categories = entry.categories
            tracks = entry.tracks
            details = entry.details
        }

        init(json: [String: Any]) {
            self.init(NovelBookPlaceTests.entry(json.merging(["sourceId": "0", "url": ""]) { old, _ in old }))
        }

        var description: String {
            "#\(id) fav=\(favorite) added=\(dateAdded) cats=\(categories) tracks=\(tracks) details=\(details ?? "nil")"
        }
    }

    @Test func casesFollowTheRules() throws {
        let cases = try Self.cases()
        #expect(cases.count >= 8)
        for testCase in cases {
            let name = testCase["name"] as? String ?? ""
            var entries = (testCase["entries"] as? [[String: Any]] ?? []).map(Self.entry)
            let expected = testCase["expected"] as? [String: Any] ?? [:]
            var navigate: String?
            if testCase["op"] as? String == "download" {
                let webIndex = try #require(entries.firstIndex { $0.id == Self.int(testCase["web"]) })
                let bookIndex = try #require(entries.firstIndex { $0.id == Self.int(testCase["book"]) })
                var web = entries[webIndex]
                var book = entries[bookIndex]
                navigate = NovelBookPlace.afterDownload(web: &web, book: &book, now: Self.int(testCase["now"]))
                    .rawValue
                entries[webIndex] = web
                entries[bookIndex] = book
            } else {
                NovelBookPlace.cleanup(&entries)
                var again = entries
                NovelBookPlace.cleanup(&again)
                #expect(again == entries, "\(name): a second run changes nothing")
            }
            #expect(navigate == expected["navigate"] as? String, "\(name)")
            let want = (expected["entries"] as? [[String: Any]] ?? []).map(Outcome.init(json:))
            #expect(entries.sorted { $0.id < $1.id }.map(Outcome.init) == want, "\(name)")
        }
    }

    @Test func casesThroughTheDatabase() async throws {
        for testCase in try Self.cases() {
            let name = testCase["name"] as? String ?? ""
            let database = try AppDatabase.inMemory()
            let entries = (testCase["entries"] as? [[String: Any]] ?? []).map(Self.entry)
            try await Self.seed(entries, in: database)
            let expected = testCase["expected"] as? [String: Any] ?? [:]
            var navigate: String?
            if testCase["op"] as? String == "download" {
                navigate = try await database.novelBookDownloaded(
                    webID: Self.int(testCase["web"]),
                    bookID: Self.int(testCase["book"]),
                    now: Self.int(testCase["now"])
                ).rawValue
            } else {
                try await database.placeDownloadedBooks()
                #expect(try await database.placeDownloadedBooks() == 0, "\(name): a second run changes nothing")
            }
            #expect(navigate == expected["navigate"] as? String, "\(name)")
            let want = (expected["entries"] as? [[String: Any]] ?? []).map(Outcome.init(json:))
            let got = try await database.writer.read { db in
                try want.compactMap { try AppDatabase.bookPlaceEntry($0.id, db: db) }
            }
            #expect(got.map(Outcome.init) == want, "\(name)")
            // A moved track keeps its whole row, and the library lists exactly the favourites.
            for entry in got {
                for track in try await database.novelTracks(novelID: entry.id) {
                    #expect(track.lastChapterRead == 3 && track.status == 1 && track.score == 7, "\(name)")
                }
            }
            let library = try await Set(database.novelLibrary().map(\.novel.id))
            #expect(library == Set(want.filter(\.favorite).map(\.id)), "\(name)")
        }
    }

    private static func seed(_ entries: [NovelBookPlace.Entry], in database: AppDatabase) async throws {
        try await database.writer.write { db in
            for category in 1 ... 3 {
                try db.execute(
                    sql: "INSERT INTO novel_category (_id, name, sort) VALUES (?, ?, ?)",
                    arguments: [category, "C\(category)", category]
                )
            }
            for entry in entries {
                try db.execute(sql: """
                INSERT INTO novel (_id, source_id, url, title, kind, favorite, date_added, file_path, file_sha256)
                VALUES (?, ?, ?, 'T', ?, ?, ?, ?, ?)
                """, arguments: [
                    entry.id, entry.sourceID, entry.url, entry.downloaded ? 2 : 0, entry.favorite, entry.dateAdded,
                    entry.downloaded ? "books/\(entry.id).epub" : nil,
                    entry.downloaded ? String(repeating: "0", count: 63) + "\(entry.id)" : nil,
                ])
                for number in 0 ..< entry.chapterCount {
                    try db.execute(
                        sql: "INSERT INTO novel_chapter (novel_id, url, name, number) VALUES (?, ?, ?, ?)",
                        arguments: [entry.id, "c/\(number)", "C\(number)", number]
                    )
                }
                for category in entry.categories {
                    var link = NovelCategoryLinkRecord(novelID: entry.id, categoryID: category)
                    try link.insert(db)
                }
                for track in entry.tracks {
                    var row = NovelTrackRecord(novelID: entry.id, trackerID: track.tracker, remoteID: track.remoteID)
                    row.lastChapterRead = 3
                    row.status = 1
                    row.score = 7
                    try row.insert(db)
                }
                if let details = entry.details {
                    try NovelExternalIDRecord(novelID: entry.id, provider: "details", value: details).insert(db)
                }
            }
        }
    }
}
