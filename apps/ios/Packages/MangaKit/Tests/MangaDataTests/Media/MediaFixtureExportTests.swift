import CryptoKit
import Foundation
import Testing
@testable import MangaData

/// The golden fixtures Android decodes in its tests: `contracts/fixtures/backup/` (monorepo root).
///
/// Run with `WRITE_MEDIA_FIXTURES=1` to (re)write them. Every run checks the committed files:
/// they decode to the fixture models, and the summary JSON matches. Gzip bytes may differ between
/// zlib builds, so the summary pins the sha256 of the uncompressed protobuf instead.
struct MediaFixtureExportTests {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // Media
        .deletingLastPathComponent() // MangaDataTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // MangaKit
        .deletingLastPathComponent() // Packages
        .deletingLastPathComponent() // ios
        .deletingLastPathComponent() // apps
        .deletingLastPathComponent() // repo root
        .appendingPathComponent("contracts/fixtures/backup")
    static let write = ProcessInfo.processInfo.environment["WRITE_MEDIA_FIXTURES"] != nil
    struct Fixture {
        let name: String
        let backup: Backup
        /// Whether the summary lists every entry, not only totals.
        let detailed: Bool
    }

    static let fixtures = [
        Fixture(name: "media_compat_small", backup: MediaFixtures.small(), detailed: true),
        Fixture(name: "media_compat_large", backup: MediaFixtures.large(), detailed: false),
    ]

    @Test func goldenFixturesMatchTheModels() throws {
        var summaries: [String: Any] = [:]
        for fixture in Self.fixtures {
            let url = Self.directory.appendingPathComponent("\(fixture.name).tachibk")
            if Self.write {
                try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
                try fixture.backup.encoded().write(to: url)
            }
            let raw = try Gzip.decompress(Data(contentsOf: url))
            #expect(raw == fixture.backup.protobuf(), "\(fixture.name) is stale; rerun with WRITE_MEDIA_FIXTURES=1")
            #expect(try Backup(protobuf: raw) == fixture.backup)
            summaries[fixture.name] = try Self.summary(fixture.backup, protobuf: raw, detailed: fixture.detailed)
        }
        let json = try JSONSerialization.data(withJSONObject: summaries, options: [.prettyPrinted, .sortedKeys])
        let summaryURL = Self.directory.appendingPathComponent("media_compat_expected.json")
        if Self.write {
            try json.write(to: summaryURL)
        }
        let committed = try JSONSerialization.jsonObject(with: Data(contentsOf: summaryURL)) as? NSDictionary
        #expect(try committed == (JSONSerialization.jsonObject(with: json) as? NSDictionary))
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func nullable(_ value: Any?) -> Any {
        value ?? NSNull()
    }

    static func summary(_ backup: Backup, protobuf: Data, detailed: Bool) throws -> [String: Any] {
        let episodes = backup.anime.flatMap(\.episodes)
        let mihon = try StockMihonShape(protobuf)
        var summary: [String: Any] = try [
            "protobufSha256": sha256(protobuf),
            "mangaOnlySha256": sha256(mihon.reencoded()),
            "mangaCount": backup.manga.count,
            "chapterCount": backup.manga.reduce(0) { $0 + $1.chapters.count },
            "mangaTitles": backup.manga.prefix(3).map(\.title),
            "animeCount": backup.anime.count,
            "episodeCount": episodes.count,
            "seenEpisodes": episodes.count(where: \.seen),
            "positionMsTotal": episodes.reduce(Int64(0)) { $0 + $1.lastSecondSeen },
            "durationMsTotal": episodes.reduce(Int64(0)) { $0 + $1.totalSeconds },
            "historyCount": backup.anime.reduce(0) { $0 + $1.history.count },
            "animeCategories": backup.animeCategories.map { ["name": $0.name, "order": $0.order, "flags": $0.flags] },
            "animeSources": backup.animeSources.map { ["id": String($0.sourceID), "name": $0.name] },
            "kinds": Dictionary(grouping: backup.anime, by: { String($0.kind) }).mapValues(\.count),
            "tracksBySyncId": Dictionary(grouping: backup.anime.flatMap(\.tracking), by: { String($0.syncID) })
                .mapValues(\.count),
            "topLevelFields": topLevelFields(protobuf),
        ]
        if let extras = backup.extras {
            summary["extras"] = extrasSummary(extras)
        }
        if detailed {
            summary["anime"] = backup.anime.map(animeSummary)
        }
        return summary
    }

    static func topLevelFields(_ protobuf: Data) throws -> [Int] {
        var reader = Protobuf.Reader(protobuf)
        return try Set(reader.fields().map(\.0)).sorted()
    }

    static func extrasSummary(_ extras: ShioriExtras) -> [String: Any] {
        [
            "formatVersion": extras.formatVersion,
            "appId": extras.appID,
            "stremioAddons": extras.stremioAddons.map {
                ["transportUrl": $0.transportURL, "position": $0.position, "enabled": $0.enabled, "addedAt": $0.addedAt]
            },
            "mediaSourceRepos": extras.mediaSourceRepos.map {
                ["url": $0.url, "name": $0.name, "kind": $0.kind, "signingKey": nullable($0.signingKey)]
            },
            "settings": extras.settings.map(settingSummary),
        ]
    }

    static func settingSummary(_ setting: BackupSetting) -> [String: Any] {
        switch setting.value {
        case let .bool(value): ["key": setting.key, "type": "bool", "value": value]
        case let .int(value): ["key": setting.key, "type": "sint64", "value": value]
        case let .double(value): ["key": setting.key, "type": "double", "value": value]
        case let .string(value): ["key": setting.key, "type": "string", "value": value]
        case let .strings(value): ["key": setting.key, "type": "strings", "value": value]
        }
    }

    static func animeSummary(_ anime: BackupAnime) -> [String: Any] {
        [
            "source": String(anime.source),
            "url": anime.url,
            "title": anime.title,
            "kind": anime.kind,
            "favorite": anime.favorite,
            "id": nullable(anime.id.map { String($0) }),
            "parentId": nullable(anime.parentID.map { String($0) }),
            "seasonNumber": anime.seasonNumber,
            "year": nullable(anime.year),
            "categories": anime.categories,
            "externalIds": anime.externalIDs.map { ["provider": $0.provider, "value": $0.value] },
            "stremioRef": nullable(anime.stremioRef.map { ["type": $0.type, "id": $0.id] }),
            "history": anime.history.map { ["url": $0.url, "lastRead": $0.lastRead, "readDuration": $0.readDuration] },
            "tracking": anime.tracking.map {
                [
                    "syncId": $0.syncID, "mediaId": $0.mediaID, "lastEpisodeSeen": Double($0.lastEpisodeSeen),
                    "score": Double($0.score), "status": $0.status, "totalEpisodes": $0.totalEpisodes,
                ]
            },
            "episodes": anime.episodes.map {
                [
                    "url": $0.url, "name": $0.name, "seen": $0.seen, "bookmark": $0.bookmark, "filler": $0.fillermark,
                    "positionMs": $0.lastSecondSeen, "durationMs": $0.totalSeconds,
                    "episodeNumber": Double($0.episodeNumber), "seasonNumber": $0.seasonNumber,
                ]
            },
        ]
    }
}
