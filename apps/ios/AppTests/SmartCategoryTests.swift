import Foundation
import GRDB
import MangaData
import Testing
@testable import Tachiyomi

/// Smart category rules, their storage and how they join the library's groups.
struct SmartCategoryTests {
    static let day: Millis = 86_400_000
    let now: Millis = 1000 * 86_400_000

    func item(
        _ id: Int64,
        source: Int64 = 2,
        status: Int = 1,
        genre: String? = nil,
        unread: Int = 3,
        read: Int = 1,
        lastRead: Millis = 0,
        lastUpdate: Millis = 0,
        latestFetch: Millis = 0,
        categories: String = ""
    ) throws -> LibraryManga {
        let row: Row = [
            "_id": id, "source": source, "url": "/m/\(id)", "title": "Manga \(id)", "status": status,
            "favorite": true, "initialized": true, "viewer": 0, "hideTitle": false, "chapter_flags": 0,
            "date_added": 0, "last_update": lastUpdate, "update_strategy": 0, "memo": "{}", "genre": genre,
            "unread": unread, "read_count": read, "bookmarks": 0, "total": unread + read, "last_read": lastRead,
            "latest_fetch": latestFetch, "category_ids": categories,
        ]
        return try LibraryManga(row: row)
    }

    var context: SmartRuleContext {
        SmartRuleContext(
            library: LibraryLogic.Context(
                downloadedIDs: [3],
                // AniList numbering: 2 completed, 5 plan to read.
                tracks: [1: [LibraryTrack(syncID: 2, status: 2, title: "")], 2: [LibraryTrack(
                    syncID: 2,
                    status: 5,
                    title: ""
                )]],
                now: now
            ),
            categoryNames: [7: "Favourites", 8: "Later"]
        )
    }

    func ids(_ items: [LibraryManga], _ rules: [SmartRule], all: Bool = true) -> [Int64] {
        let category = SmartCategory(name: "Test", matchAll: all, rules: rules)
        return items.filter { SmartCategoryLogic.matches($0, category, context) }.map(\.id)
    }

    @Test func unreadAndDownloadRules() throws {
        let items = try [item(1, unread: 12), item(2, unread: 0), item(3, unread: 4), item(4, source: 0)]
        #expect(ids(items, [SmartRule(.unreadAtLeast, value: 10)]) == [1])
        #expect(ids(items, [SmartRule(.hasUnread)]) == [1, 3, 4])
        // Downloaded, or local (source 0), which is always on the device.
        #expect(ids(items, [SmartRule(.downloaded)]) == [3, 4])
    }

    @Test func genreSourceAndStatusRules() throws {
        let items = try [
            item(1, source: 5, status: 2, genre: "Action, Romance"),
            item(2, source: 6, status: 1, genre: "Comedy"),
            item(3, source: 5, status: 6),
        ]
        #expect(ids(items, [SmartRule(.genreIs, text: "romance ")]) == [1])
        #expect(ids(items, [SmartRule(.genreIsNot, text: "Romance")]) == [2, 3])
        #expect(ids(items, [SmartRule(.sourceIs, value: 5)]) == [1, 3])
        #expect(ids(items, [SmartRule(.sourceStatus, value: 6)]) == [3])
        // An empty genre matches nothing.
        #expect(ids(items, [SmartRule(.genreIs, text: "")]).isEmpty)
    }

    @Test func trackerStatusRule() throws {
        let items = try [item(1), item(2), item(3)]
        #expect(ids(items, [SmartRule(.trackerStatus, value: Int64(TrackStatusBadge.completed.rawValue))]) == [1])
        #expect(ids(items, [SmartRule(.trackerStatus, value: Int64(TrackStatusBadge.planToRead.rawValue))]) == [2])
    }

    @Test func dateRules() throws {
        let items = try [
            item(1, lastRead: now - 2 * Self.day, lastUpdate: now - 3 * Self.day),
            item(2, lastRead: now - 40 * Self.day, latestFetch: now - 6 * Self.day),
            item(3, lastRead: 0, lastUpdate: now - 30 * Self.day),
        ]
        #expect(ids(items, [SmartRule(.updatedWithin, value: 7)]) == [1, 2])
        #expect(ids(items, [SmartRule(.lastReadWithin, value: 7)]) == [1])
        // Never read is neither recent nor old.
        #expect(ids(items, [SmartRule(.lastReadOlderThan, value: 30)]) == [2])
    }

    @Test func categoryRuleMatchesByName() throws {
        let items = try [item(1, categories: "7"), item(2, categories: "8,7"), item(3)]
        #expect(ids(items, [SmartRule(.inCategory, text: "favourites")]) == [1, 2])
        #expect(ids(items, [SmartRule(.inCategory, text: "Gone")]).isEmpty)
    }

    @Test func allAndAny() throws {
        let items = try [item(1, genre: "Action", unread: 12), item(2, genre: "Action", unread: 1), item(3, unread: 20)]
        let rules = [SmartRule(.unreadAtLeast, value: 10), SmartRule(.genreIs, text: "Action")]
        #expect(ids(items, rules, all: true) == [1])
        #expect(ids(items, rules, all: false) == [1, 2, 3])
        // No rules: nothing, rather than everything.
        #expect(ids(items, []).isEmpty)
    }

    @Test func presetsMatchTheirPromise() throws {
        let presets = Dictionary(uniqueKeysWithValues: SmartCategoryLogic.presets(stalledDays: 30)
            .map { ($0.name, $0) })
        let items = try [
            item(1, unread: 15, lastRead: now - 45 * Self.day, lastUpdate: now - 2 * Self.day),
            item(2, unread: 2, lastRead: now - 3 * Self.day),
        ]
        func matching(_ name: String) throws -> [Int64] {
            let preset = try #require(presets[name])
            return items.filter { SmartCategoryLogic.matches($0, preset, context) }.map(\.id)
        }
        #expect(try matching("Binge-ready") == [1])
        #expect(try matching("Updated this week") == [1])
        #expect(try matching("Stalled") == [1])
        #expect(try matching("Finished on tracker") == [1])
    }

    @Test func groupsComeAfterCategoriesWithStableNegativeIDs() throws {
        let binge = SmartCategory(name: "Binge", rules: [SmartRule(.unreadAtLeast, value: 10)], sort: "e")
        let items = try [item(1, unread: 12), item(2, unread: 1)]
        let groups = SmartCategoryLogic.groups(items, smart: [binge], context: context)
        #expect(groups.count == 1)
        #expect(groups[0].id == binge.groupID)
        #expect(groups[0].id < 0)
        #expect(groups[0].category.name == "✨ Binge")
        #expect(groups[0].items.map(\.id) == [1])
        // The category's own sort is carried, so the library sorts it like any other.
        #expect(LibraryLogic.categorySort(groups[0].category.mangaOrder)?.sort == .unread)
        var renamed = binge
        renamed.name = "Other"
        #expect(renamed.groupID == binge.groupID)
        #expect(SmartCategory(name: "Binge", rules: []).groupID != binge.groupID)
    }

    @Test func jsonRoundTripsAndSkipsUnknownRules() {
        let category = SmartCategory(name: "A", matchAll: false, rules: [
            SmartRule(.genreIs, text: "Action"), SmartRule(.sourceIs, value: 123_456_789_012),
        ])
        let json = SmartCategoryStore.encode([category])
        #expect(SmartCategoryStore.decode(json) == [category])
        // A newer build's rule kind is dropped rather than losing the whole list.
        let newer = """
        [{"id":"\(category.id.uuidString)","name":"A","rules":[{"kind":"futureRule","value":1},\
        {"kind":"hasUnread"}],"extra":true}]
        """
        let decoded = SmartCategoryStore.decode(newer)
        #expect(decoded.count == 1)
        #expect(decoded.first?.rules == [SmartRule(.hasUnread, value: 0)])
        #expect(decoded.first?.matchAll == true)
        #expect(SmartCategoryStore.decode("not json").isEmpty)
    }

    @Test @MainActor func storeSavesMovesDeletesAndReloads() throws {
        let defaults = try #require(UserDefaults(suiteName: "smart-\(UUID().uuidString)"))
        let store = SmartCategoryStore(defaults: defaults)
        let first = SmartCategory(name: "One", rules: [SmartRule(.hasUnread)])
        let second = SmartCategory(name: "Two", rules: [SmartRule(.downloaded)])
        store.save(first)
        store.save(second)
        store.move(from: [1], to: 0)
        #expect(store.categories.map(\.name) == ["Two", "One"])
        store.setSort("e", groupID: first.groupID)
        #expect(store.category(groupID: first.groupID)?.sort == "e")
        store.delete(id: second.id)
        #expect(SmartCategoryStore(defaults: defaults).categories.map(\.name) == ["One"])
        // Another device's list arriving in the defaults.
        defaults.set(SmartCategoryStore.encode([second]), forKey: SmartCategoryStore.key)
        store.reload()
        #expect(store.categories == [second])
        #expect(SyncedSettings.kinds[SmartCategoryStore.key] == .string)
    }

    @Test @MainActor func hiddenIsKeptButLeftOutOfTheLibrary() throws {
        let defaults = try #require(UserDefaults(suiteName: "smart-\(UUID().uuidString)"))
        let store = SmartCategoryStore(defaults: defaults)
        let one = SmartCategory(name: "One", rules: [SmartRule(.hasUnread)])
        store.save(one)
        // Not written while off, so older builds read the same JSON.
        #expect(!SmartCategoryStore.encode(store.categories).contains("hidden"))
        store.setHidden(true, id: one.id)
        #expect(store.visible.isEmpty)
        #expect(SmartCategoryStore(defaults: defaults).categories.first?.hidden == true)
        // The Default switch is this device's own, not a synced setting.
        store.hideCoveredDefault = true
        #expect(SmartCategoryStore(defaults: defaults).hideCoveredDefault)
        #expect(SyncedSettings.kinds[SmartCategoryStore.hideCoveredDefaultKey] == nil)
    }

    @Test func coveredDefaultHidesOnlyWhenOn() throws {
        var favourites = CategoryRecord(name: "Favourites", order: 0)
        favourites.id = 7
        let binge = [SmartCategory(name: "Binge", rules: [SmartRule(.unreadAtLeast, value: 10)])]
        func shown(_ items: [LibraryManga], enabled: Bool) -> [Int64] {
            let stored = LibraryLogic.group(items, categories: [favourites])
            let smart = SmartCategoryLogic.groups(items, smart: binge, context: context)
            return SmartCategoryLogic.droppingCoveredDefault(stored, smart: smart, enabled: enabled).map(\.id)
        }
        let items = try [item(1, unread: 12), item(2, unread: 11), item(3, unread: 1, categories: "7")]
        #expect(shown(items, enabled: false) == [CategoryRecord.defaultID, 7])
        #expect(shown(items, enabled: true) == [7])
        // One series in Default that no smart category shows brings Default back.
        #expect(try shown(items + [item(4, unread: 2)], enabled: true) == [CategoryRecord.defaultID, 7])
        // Without smart categories nothing hides.
        let stored = LibraryLogic.group(items, categories: [favourites])
        #expect(SmartCategoryLogic.droppingCoveredDefault(stored, smart: [], enabled: true).count == 2)
    }
}
