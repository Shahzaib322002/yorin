import Foundation
import GRDB
import MangaData
import Testing
@testable import Tachiyomi

/// Stalled series, tracker status badges and the typo-tolerant library search.
struct LibraryInsightsTests {
    static let day: Millis = 86_400_000
    let now: Millis = 1000 * 86_400_000

    func item(
        _ id: Int64,
        _ title: String = "Manga",
        author: String? = nil,
        genre: String? = nil,
        unread: Int = 3,
        lastRead: Millis = 0
    ) throws -> LibraryManga {
        let row: Row = [
            "_id": id, "source": 2, "url": "/m/\(id)", "title": title, "status": 1, "favorite": true,
            "initialized": true, "viewer": 0, "hideTitle": false, "chapter_flags": 0, "date_added": 0,
            "last_update": 0, "update_strategy": 0, "memo": "{}", "author": author, "genre": genre,
            "unread": unread, "read_count": 1, "bookmarks": 0, "total": unread + 1, "last_read": lastRead,
            "latest_fetch": 0, "category_ids": "",
        ]
        return try LibraryManga(row: row)
    }

    // MARK: Stalled

    @Test func stalledNeedsAnOldReadAndUnreadChapters() throws {
        let old = try item(1, lastRead: now - 31 * Self.day)
        #expect(LibraryLogic.isStalled(old, days: 30, now: now))
        #expect(!LibraryLogic.isStalled(old, days: 60, now: now))
        #expect(try !LibraryLogic.isStalled(item(2, lastRead: now - 10 * Self.day), days: 30, now: now))
        // Exactly the threshold counts.
        #expect(try LibraryLogic.isStalled(item(3, lastRead: now - 14 * Self.day), days: 14, now: now))
        // Caught up, or never started: not stalled.
        #expect(try !LibraryLogic.isStalled(item(4, unread: 0, lastRead: now - 90 * Self.day), days: 30, now: now))
        #expect(try !LibraryLogic.isStalled(item(5, lastRead: 0), days: 30, now: now))
    }

    @Test func stalledFilterUsesTheContextsThreshold() throws {
        let items = try [item(1, lastRead: now - 40 * Self.day), item(2, lastRead: now - 5 * Self.day)]
        var context = LibraryLogic.Context(stalledDays: 30, now: now)
        #expect(LibraryLogic.filter(items, .init(stalled: true), context: context).map(\.id) == [1])
        #expect(LibraryLogic.filter(items, .init(), context: context).count == 2)
        // Turned off in settings: nothing is stalled.
        context.stalledDays = nil
        #expect(LibraryLogic.filter(items, .init(stalled: true), context: context).isEmpty)
        #expect(LibraryLogic.Filters(stalled: true).activeCount == 1)
    }

    @Test @MainActor func insightsSettingsDefaultOnAndClampDays() throws {
        let defaults = try #require(UserDefaults(suiteName: "insights-\(UUID().uuidString)"))
        let settings = LibraryInsightsSettings(defaults: defaults)
        #expect(settings.stalledEnabled)
        #expect(settings.statusBadges)
        #expect(settings.stalledDays == 30)
        #expect(!settings.stalledFilter)
        defaults.set(45, forKey: LibraryInsightsSettings.Keys.stalledDays)
        #expect(LibraryInsightsSettings(defaults: defaults).stalledDays == 30)
        settings.stalledDays = 90
        settings.stalledEnabled = false
        let reloaded = LibraryInsightsSettings(defaults: defaults)
        #expect(reloaded.stalledDays == 90)
        #expect(reloaded.activeStalledDays == nil)
        #expect(!reloaded.stalledFilterActive)
    }

    // MARK: Status badges

    @Test func trackerStatusesMapToOneBadgeSet() {
        #expect(TrackStatusBadge.from(syncID: 2, status: 2) == .completed)
        #expect(TrackStatusBadge.from(syncID: 2, status: 3) == .onHold)
        #expect(TrackStatusBadge.from(syncID: 2, status: 6) == .reading)
        #expect(TrackStatusBadge.from(syncID: 1, status: 6) == .planToRead)
        #expect(TrackStatusBadge.from(syncID: 1, status: 4) == .dropped)
        #expect(TrackStatusBadge.from(syncID: 3, status: 5) == .planToRead)
        #expect(TrackStatusBadge.from(syncID: 7, status: 3) == .dropped)
        #expect(TrackStatusBadge.from(syncID: 7, status: 0) == .reading)
        #expect(TrackStatusBadge.from(syncID: 7, status: 1) == .planToRead)
        #expect(TrackStatusBadge.from(syncID: 2, status: 99) == nil)
    }

    @Test func theMostSettledStatusWinsAndReadingStaysOffCovers() {
        let tracks = [
            LibraryTrack(syncID: 2, status: 1, title: "A"),
            LibraryTrack(syncID: 1, status: 2, title: "A"),
        ]
        #expect(TrackStatusBadge.summary(tracks) == .completed)
        #expect(TrackStatusBadge.summary([]) == nil)
        #expect(!TrackStatusBadge.reading.isShownOnCovers)
        #expect(TrackStatusBadge.dropped.isShownOnCovers)
    }

    // MARK: Fuzzy search

    func score(_ query: String, _ fields: [FuzzySearch.Field]) -> Double? {
        FuzzySearch.score(FuzzySearch.Query(query), fields: fields)
    }

    func title(_ text: String) -> [FuzzySearch.Field] {
        [FuzzySearch.Field(text: text, weight: 1)]
    }

    @Test func normalisesCaseAccentsAndPunctuation() {
        #expect(FuzzySearch.normalize("Pokémon: Adventures!") == "pokemon adventures")
        #expect(FuzzySearch.normalize("Don't  Toy—With Me, Miss Nagatoro") == "dont toy with me miss nagatoro")
        #expect(FuzzySearch.normalize("ＦＵＬＬ　Ｍｅｔａｌ") == "full metal")
        #expect(score("pokemon", title("Pokémon Adventures")) != nil)
        #expect(score("Dont toy", title("Don't Toy With Me")) != nil)
        #expect(score("kimetsu yaiba", title("Kimetsu no Yaiba!")) != nil)
    }

    @Test func toleratesTypos() {
        #expect(score("berserl", title("Berserk")) != nil)
        #expect(score("bersrek", title("Berserk")) != nil)
        #expect(score("vinland saag", title("Vinland Saga")) != nil)
        #expect(score("kimetzu", title("Kimetsu no Yaiba")) != nil)
        // Short words must match exactly; long ones can't be too far off.
        #expect(score("bok", title("Berserk")) == nil)
        #expect(score("blaster", title("Berserk")) == nil)
        #expect(FuzzySearch.distance("berserk", "bersekr") == 1)
        #expect(FuzzySearch.distance("kitten", "sitting") == 3)
        #expect(FuzzySearch.distance("kitten", "sitting", limit: 1) == 2)
    }

    @Test func everyWordMustMatchAndExclusionsStillWork() {
        let fields = title("Blue Lock")
        #expect(score("blue lock", fields) != nil)
        #expect(score("blue piece", fields) == nil)
        #expect(score("blue -lock", fields) == nil)
        #expect(score("-piece", fields) != nil)
    }

    @Test func ranksExactThenPrefixThenTypos() throws {
        let exact = try #require(score("one piece", title("One Piece")))
        let longer = try #require(score("one piece", title("One Piece Party")))
        let inside = try #require(score("piece", title("One Piece")))
        let typo = try #require(score("one peice", title("One Piece")))
        #expect(exact >= longer)
        #expect(longer > typo)
        #expect(exact > inside)
    }

    @Test func librarySearchUsesTrackerTitlesAndAuthors() throws {
        let items = try [
            item(1, "Shingeki no Kyojin", author: "Hajime Isayama"),
            item(2, "Berserk", author: "Kentaro Miura", genre: "Action, Drama"),
            item(3, "Blue Lock"),
        ]
        let context = LibraryLogic.Context(tracks: [1: [LibraryTrack(syncID: 2, status: 1, title: "Attack on Titan")]])
        #expect(LibraryLogic.filter(items, .init(query: "atack titan"), context: context).map(\.id) == [1])
        #expect(LibraryLogic.filter(items, .init(query: "isayma"), context: context).map(\.id) == [1])
        #expect(LibraryLogic.filter(items, .init(query: "drama"), context: context).map(\.id) == [2])
        // Genres need the word itself, not a near miss.
        #expect(LibraryLogic.filter(items, .init(query: "dramma"), context: context).isEmpty)
    }

    @Test func searchResultsAreRankedWithinGroups() throws {
        let items = try [item(1, "The Blue Period"), item(2, "Blue Lock"), item(3, "Bluelock Fanbook")]
        let group = LibraryLogic.Group(category: LibraryLogic.defaultCategory, items: items)
        let ranked = LibraryLogic.ranked([group], query: "blue lock", context: .init())
        #expect(ranked.first?.items.first?.id == 2)
        #expect(LibraryLogic.ranked([group], query: "", context: .init()).first?.items.map(\.id) == [1, 2, 3])
    }
}
