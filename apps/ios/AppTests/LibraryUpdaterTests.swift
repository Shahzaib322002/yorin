import CryptoKit
import ExtensionRuntime
import Foundation
import MangaCore
import MangaData
import Testing
@testable import Tachiyomi

/// A placeholder repository address; nothing is fetched from it.
private let testRepository = URL(string: "https://example.com/index.json")!

/// Runs the real updater against a tiny extension whose chapter list grows on each call.
@MainActor
struct LibraryUpdaterTests {
    /// One source; every getMangaUpdate returns one more chapter than the last.
    static let script = """
    var calls = 0;
    var __extension = { default: {
      api: 1,
      sources: [{}],
      describe: function () { return JSON.stringify({ name: "Counter", lang: "en", baseUrl: "https://counter.test",
        supportsLatest: false, versionId: 1, id: null, client: { userAgent: null, headers: {}, rateLimits: [] },
        preferences: [] }); },
      invoke: function (i, method, args, cb) {
        if (method !== "getMangaUpdate") { cb("unsupported", null); return; }
        calls += 1;
        var chapters = [];
        for (var n = calls + 1; n >= 1; n--) {
          chapters.push({ url: "/c/" + n, name: "Ch." + n, date_upload: n * 1000, chapter_number: -1, scanlator: null });
        }
        var manga = JSON.parse(args)[0];
        cb(null, JSON.stringify({ manga: manga, chapters: chapters }));
      },
      rateLimitFor: function () { return null; },
      cookiesFor: function () { return "[]"; }
    } };
    """

    func makeApp() async throws -> (AppModel, AppPreferences, MangaRecord) {
        let app = AppModel.preview()
        let digest = SHA256.hash(data: Data(Self.script.utf8)).map { String(format: "%02x", $0) }.joined()
        let info = ExtensionInfo(
            name: "Counter", pkg: "en.counter", versionCode: 1, versionName: "1.1", lang: "en", nsfw: false,
            api: 1, file: "en.counter.js", sha256: digest, sources: []
        )
        try await app.extensions.install(
            script: Data(Self.script.utf8),
            info: info,
            repository: testRepository
        )
        await app.refreshSources()
        let sourceID = try #require(app.sources.first?.id)

        let suite = "tests.\(UUID().uuidString)"
        let preferences = AppPreferences(defaults: UserDefaults(suiteName: suite)!)
        preferences.libraryUpdateRestrictions = []
        preferences.libraryUpdateRefreshDetails = false

        let inserted = try await app.database.networkToLocalManga(
            SManga(url: "/m/1", title: "Counter manga"),
            source: sourceID
        )
        let mangaID = try #require(inserted.id)
        try await app.database.setFavorite(mangaID: mangaID, true)
        let manga = try #require(try await app.database.manga(id: mangaID))
        return (app, preferences, manga)
    }

    @Test func fetchesAndSyncsNewChapters() async throws {
        let (app, preferences, manga) = try await makeApp()
        let mangaID = try #require(manga.id)

        await app.updater.run(app: app, preferences: preferences)
        #expect(try await app.database.chapters(mangaID: mangaID).count == 2)

        await app.updater.run(app: app, preferences: preferences)
        let chapters = try await app.database.chapters(mangaID: mangaID)
        #expect(chapters.map(\.name) == ["Ch.3", "Ch.2", "Ch.1"])
        #expect(app.updater.failures.isEmpty)
        #expect(app.updater.progress == nil)
        #expect(preferences.lastLibraryUpdate > 0)
    }

    @Test func queuesNewChaptersForDownloadWhenEnabled() async throws {
        let (app, preferences, manga) = try await makeApp()
        preferences.downloadNewChapters = true
        await app.updater.run(app: app, preferences: preferences)
        // The first update adds the manga's chapters after it was added to the library.
        #expect(Set(app.downloads.queue.map(\.chapter.url)) == ["/c/1", "/c/2"])
        app.downloads.clearQueue()
        #expect(manga.favorite)
    }

    @Test func honoursRestrictions() async throws {
        let (app, preferences, manga) = try await makeApp()
        await app.updater.run(app: app, preferences: preferences)
        // Now it has unread chapters, so "skip series with unread chapters" leaves it alone.
        preferences.libraryUpdateRestrictions = [UpdateRestriction.hasUnread.rawValue]
        await app.updater.run(app: app, preferences: preferences)
        let mangaID = try #require(manga.id)
        #expect(try await app.database.chapters(mangaID: mangaID).count == 2)
    }
}
