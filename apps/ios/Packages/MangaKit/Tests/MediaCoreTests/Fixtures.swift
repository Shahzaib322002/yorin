import Foundation
@testable import MediaCore

/// The shared fixtures in `contracts/fixtures` at the monorepo root, the same files the Android tests read.
enum Fixtures {
    static let root: URL = {
        var url = URL(fileURLWithPath: #filePath)
        // Fixtures.swift, MediaCoreTests, Tests, MangaKit, Packages, ios, apps.
        for _ in 0 ..< 7 {
            url.deleteLastPathComponent()
        }
        return url.appendingPathComponent("contracts/fixtures")
    }()

    static func data(_ path: String) throws -> Data {
        try Data(contentsOf: root.appendingPathComponent(path))
    }

    static func text(_ path: String) throws -> String {
        try String(bytes: data(path), encoding: .utf8) ?? ""
    }

    static func json(_ path: String) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: data(path)) as? [String: Any] ?? [:]
    }
}

/// Loose JSON accessors: `nil` for missing and `null`.
enum JSONValue {
    static func int64(_ value: Any?) -> Int64? {
        (value as? NSNumber)?.int64Value
    }

    static func int(_ value: Any?) -> Int? {
        (value as? NSNumber)?.intValue
    }

    static func double(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }

    static func string(_ value: Any?) -> String? {
        value as? String
    }

    static func bool(_ value: Any?) -> Bool {
        (value as? NSNumber)?.boolValue ?? false
    }

    static func object(_ value: Any?) -> [String: Any]? {
        value as? [String: Any]
    }

    static func array(_ value: Any?) -> [Any] {
        value as? [Any] ?? []
    }
}

/// Records requests and answers from a fixed table; unknown URLs throw.
final class StubMediaHTTP: MediaHTTP, @unchecked Sendable {
    private let lock = NSLock()
    private let responses: [String: MediaHTTPResponse]
    private var log: [String] = []

    init(_ responses: [String: MediaHTTPResponse]) {
        self.responses = responses
    }

    var requests: [String] {
        lock.withLock { log }
    }

    func get(_ url: String, headers _: [String: String]) async throws -> MediaHTTPResponse {
        lock.withLock { log.append(url) }
        guard let response = responses[url] else { throw URLError(.cannotFindHost) }
        return response
    }
}

/// A settable clock for cache tests.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int64

    init(_ start: Int64) {
        value = start
    }

    var now: Int64 {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

import Testing

/// Every table-driven test reads its cases from these files; an unreadable file would make those loops pass
/// vacuously, so their presence is checked on its own.
@Test(arguments: [
    "subtitles/expected.json", "hls/expected.json", "logic-cases.json", "anizip/expected.json",
    "aniskip/expected.json", "opensubtitles/expected.json", "stremio/cinemeta_manifest.json",
    "jellyfin/expected.json", "jellyfin/item_movie.json", "jellyfin/item_series.json", "jellyfin/shows_episodes.json",
    "jellyfin/playback_info.json", "jellyfin/views.json", "jellyfin/items_resume.json", "torbox/expected.json",
    "torbox/mylist.json", "anime-match/cases.json", "anime-match/answers.json",
])
func sharedFixtureIsReadable(_ path: String) throws {
    #expect(try !Fixtures.json(path).isEmpty)
}
