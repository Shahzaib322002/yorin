import Foundation
import Testing
@testable import MangaData
@testable import YorinAccount

/// `contracts/fixtures/sync/merge-cases.json`, the merge cases every Yorin app must pass.
enum SyncFixtures {
    static let root: URL = {
        var url = URL(fileURLWithPath: #filePath)
        // MergeFixtureTests.swift, YorinAccountTests, Tests, MangaKit, Packages, ios, apps.
        for _ in 0 ..< 7 {
            url.deleteLastPathComponent()
        }
        return url.appendingPathComponent("contracts/fixtures/sync")
    }()

    struct Case: Sendable, CustomTestStringConvertible {
        var name: String
        var table: CloudTable
        var local: CloudRow?
        var incoming: CloudRow
        var expectIncoming: Bool

        var testDescription: String {
            name
        }
    }

    static func cases() throws -> [Case] {
        let data = try Data(contentsOf: root.appendingPathComponent("merge-cases.json"))
        let json = try JSONDecoder().decode(CloudJSON.self, from: data)
        return try (json["cases"]?.array ?? []).map { entry in
            let table = try #require(entry["table"]?.string.flatMap(CloudTable.init(rawValue:)))
            let local = entry["local"]?.object.flatMap { CloudRow(table: table, json: $0) }
            let incoming = try #require(entry["incoming"]?.object.flatMap { CloudRow(table: table, json: $0) })
            return Case(
                name: entry["name"]?.string ?? "",
                table: table,
                local: local,
                incoming: incoming,
                expectIncoming: entry["expect"]?.string == "incoming"
            )
        }
    }
}

struct MergeFixtureTests {
    @Test func fixtureFileHasCases() throws {
        #expect(try SyncFixtures.cases().count >= 14)
    }

    @Test(arguments: try SyncFixtures.cases())
    func mergeCase(_ fixture: SyncFixtures.Case) {
        #expect(CloudMerge.incomingWins(local: fixture.local, incoming: fixture.incoming) == fixture.expectIncoming)
    }

    /// The same cases through the database: the local row is written as this device's state, the incoming one
    /// applied as a pull would, and the result read back.
    @Test(arguments: try SyncFixtures.cases().filter { $0.table == .library })
    func libraryCaseThroughTheDatabase(_ fixture: SyncFixtures.Case) async throws {
        let database = try AppDatabase.inMemory()
        if let local = fixture.local {
            _ = try await database.cloudApply([local], offset: 0)
        }
        let before = try await database.cloudLocalRow(fixture.incoming)
        _ = try await database.cloudApply([fixture.incoming], offset: 0)
        let after = try await database.cloudLocalRow(fixture.incoming)
        if fixture.expectIncoming {
            if fixture.incoming.deleted {
                #expect(after?.data["favorite"] == .bool(false))
            } else {
                #expect(after?.data["title"] == fixture.incoming.data["title"])
                #expect(after?.data["favorite"] == fixture.incoming.data["favorite"] ?? .bool(true))
            }
        } else if let local = fixture.local {
            #expect(after?.data["title"] == local.data["title"])
            #expect(after?.data["favorite"] == local.data["favorite"] ?? .bool(true))
        } else {
            #expect(after == nil)
            #expect(before == nil)
        }
    }

    @Test(arguments: try SyncFixtures.cases().filter { $0.table == .progress })
    func progressCaseThroughTheDatabase(_ fixture: SyncFixtures.Case) async throws {
        let database = try AppDatabase.inMemory()
        // The title and its unit exist, so both sides apply in full.
        try await TestTitles.make(for: fixture.incoming, in: database)
        if let local = fixture.local {
            _ = try await database.cloudApply([local], offset: 0)
        }
        _ = try await database.cloudApply([fixture.incoming], offset: 0)
        let after = try #require(try await database.cloudLocalRow(fixture.incoming))
        let winner = fixture.expectIncoming ? fixture.incoming : try #require(fixture.local)
        for field in ["watched", "position_ms", "read", "last_page"] where winner.data[field] != nil {
            #expect(after.data[field] == winner.data[field], "\(field)")
        }
    }
}

/// Library entries and units for the progress cases.
enum TestTitles {
    static func make(for row: CloudRow, in database: AppDatabase) async throws {
        let item = try #require(CloudKeys.parseItem(row.itemKey))
        if item.manga {
            let manga = try await database.networkToLocalManga(.init(url: item.url, title: "M"), source: item.source)
            let chapterURL = String(row.unitKey.dropFirst(3))
            try await database.syncChapters([.init(url: chapterURL, name: "Ch. 1", chapterNumber: 1)], manga: manga)
        } else {
            let media = try await database.networkToLocalMedia(MediaRecord(sourceID: item.source, url: item.url, title: "A"))
            let parts = row.unitKey.split(separator: ":")
            let mediaID = try #require(media.id)
            let season = Double(parts[1]) ?? 1
            let number = Double(parts[2]) ?? 1
            try await database.writer.write { db in
                var episode = MediaEpisodeRecord(mediaID: mediaID, url: "/ep/\(number)", name: "E", episodeNumber: number)
                episode.seasonNumber = season
                try episode.insert(db)
            }
        }
    }
}

extension AppDatabase {
    /// This device's row for `row`'s key, on its own clock.
    func cloudLocalRow(_ row: CloudRow) async throws -> CloudRow? {
        try await writer.read { db in
            try CloudLocalReader(db: db).local(for: row, categories: [:])
        }
    }
}
