import Foundation
import GRDB
import MangaCore
import MangaData
import Testing
@testable import Tachiyomi

/// Why each series is or isn't checked by a library update, the update categories, and the
/// "What gets updated" preview built from them.
@MainActor
struct LibraryUpdateRulesTests {
    func item(
        _ id: Int64,
        title: String? = nil,
        status: Int = 1,
        unread: Int = 0,
        read: Int = 0,
        total: Int = 0,
        onlyOnce: Bool = false,
        initialized: Bool = true,
        categories: [Int64] = []
    ) throws -> LibraryManga {
        let row: Row = [
            "_id": id, "source": 2, "url": "/m/\(id)", "title": title ?? "M\(id)", "status": status,
            "favorite": true, "initialized": initialized, "viewer": 0, "hideTitle": false, "chapter_flags": 0,
            "date_added": 0, "last_update": 0, "update_strategy": onlyOnce ? 1 : 0, "memo": "{}",
            "unread": unread, "read_count": read, "bookmarks": 0, "total": total, "last_read": 0,
            "latest_fetch": 0, "category_ids": categories.map(String.init).joined(separator: ","),
        ]
        return try LibraryManga(row: row)
    }

    static let all = Set(UpdateRestriction.allCases.map(\.rawValue))

    func decide(
        _ item: LibraryManga,
        restrictions: Set<String> = all,
        included: Set<Int64> = [],
        excluded: Set<Int64> = [],
        categoryID: Int64? = nil,
        track: TrackStatusBadge? = nil
    ) -> LibraryUpdateDecision {
        let rules = LibraryUpdateRules(
            restrictions: restrictions,
            includedCategories: included,
            excludedCategories: excluded,
            categoryID: categoryID
        )
        return LibraryUpdateLogic.decision(for: item, rules: rules, trackStatus: track)
    }

    // MARK: Each reason

    @Test func checksAnOrdinarySeries() throws {
        #expect(try decide(item(1, read: 5, total: 5)) == .willUpdate)
    }

    @Test func explainsEachRestriction() throws {
        #expect(try decide(item(1, status: 2)) == .skipped(.completed))
        #expect(try decide(item(1, read: 2, total: 2), track: .completed) == .skipped(.trackerFinished))
        #expect(try decide(item(1, read: 2, total: 2), track: .dropped) == .skipped(.trackerFinished))
        #expect(try decide(item(1, unread: 3, read: 1, total: 4)) == .skipped(.hasUnread))
        #expect(try decide(item(1, read: 0, total: 5)) == .skipped(.notStarted))
        #expect(try decide(item(1, onlyOnce: true)) == .skipped(.onlyFetchOnce))
    }

    @Test func restrictionsApplyOnlyWhenOn() throws {
        #expect(try decide(item(1, status: 2), restrictions: []) == .willUpdate)
        #expect(try decide(item(1), restrictions: [], track: .dropped) == .willUpdate)
        #expect(try decide(item(1, unread: 3, read: 1, total: 4), restrictions: []) == .willUpdate)
        #expect(try decide(item(1, read: 0, total: 5), restrictions: []) == .willUpdate)
        // "Only fetch once" is the series' own setting, so it always applies.
        #expect(try decide(item(1, onlyOnce: true), restrictions: []) == .skipped(.onlyFetchOnce))
        // ... once the series has been fetched.
        #expect(try decide(item(1, onlyOnce: true, initialized: false)) == .willUpdate)
    }

    @Test func trackerStatusesStillReadingAreChecked() throws {
        for status in [TrackStatusBadge.reading, .onHold, .planToRead] {
            #expect(try decide(item(1), track: status) == .willUpdate)
        }
    }

    @Test func includedAndExcludedCategories() throws {
        let inReading = try item(1, categories: [5])
        let uncategorised = try item(2)
        #expect(decide(inReading, excluded: [5]) == .skipped(.excludedCategory))
        #expect(decide(uncategorised, included: [5]) == .skipped(.notIncluded))
        #expect(decide(inReading, included: [5]) == .willUpdate)
        // The default category is "no categories".
        #expect(decide(uncategorised, excluded: [CategoryRecord.defaultID]) == .skipped(.excludedCategory))
        #expect(decide(uncategorised, included: [CategoryRecord.defaultID]) == .willUpdate)
        #expect(decide(inReading, included: [CategoryRecord.defaultID]) == .skipped(.notIncluded))
    }

    @Test func excludedCategoryWinsOverIncluded() throws {
        let both = try item(1, categories: [5, 6])
        #expect(decide(both, included: [5], excluded: [6]) == .skipped(.excludedCategory))
        #expect(decide(both, included: [5]) == .willUpdate)
    }

    @Test func updatingOneCategoryIgnoresIncludeAndExclude() throws {
        let inReading = try item(1, categories: [5])
        #expect(decide(inReading, excluded: [5], categoryID: 5) == .willUpdate)
        #expect(decide(inReading, included: [6], categoryID: 5) == .willUpdate)
        #expect(try decide(item(2), categoryID: 5) == .skipped(.outsideCategory))
        #expect(try decide(item(2), categoryID: CategoryRecord.defaultID) == .willUpdate)
        // Restrictions still apply within the category.
        #expect(try decide(item(3, status: 2, categories: [5]), categoryID: 5) == .skipped(.completed))
    }

    // MARK: Precedence

    @Test func firstReasonWins() throws {
        // Every reason at once: the category exclusion comes first.
        let everything = try item(1, status: 2, unread: 5, read: 0, total: 5, onlyOnce: true, categories: [5])
        #expect(decide(everything, excluded: [5], track: .completed) == .skipped(.excludedCategory))
        #expect(decide(everything, included: [6], track: .completed) == .skipped(.notIncluded))
        #expect(decide(everything, track: .completed) == .skipped(.completed))
        var rest = Self.all
        rest.remove(UpdateRestriction.completed.rawValue)
        #expect(decide(everything, restrictions: rest, track: .completed) == .skipped(.trackerFinished))
        rest.remove(UpdateRestriction.trackerFinished.rawValue)
        #expect(decide(everything, restrictions: rest, track: .completed) == .skipped(.hasUnread))
        rest.remove(UpdateRestriction.hasUnread.rawValue)
        #expect(decide(everything, restrictions: rest) == .skipped(.notStarted))
        rest.remove(UpdateRestriction.notStarted.rawValue)
        #expect(decide(everything, restrictions: rest) == .skipped(.onlyFetchOnce))
        #expect(LibraryUpdateSkipReason.allCases == LibraryUpdateSkipReason.allCases.sorted())
    }

    @Test func candidatesFollowDecisions() throws {
        let items = try [item(1), item(2, read: 1, total: 1), item(3, categories: [5])]
        let tracks = [Int64(2): [LibraryTrack(syncID: 2, status: 2, title: "Done")]]
        let rules = LibraryUpdateRules(restrictions: Self.all, excludedCategories: [5])
        #expect(LibraryUpdateLogic.candidates(items, rules: rules, tracks: tracks).map(\.id) == [1])
        // Without tracks the tracker rule cannot apply.
        #expect(LibraryUpdateLogic.candidates(items, rules: rules).map(\.id) == [1, 2])
    }

    // MARK: Preview

    @Test func previewGroupsSkippedSeriesByReason() throws {
        let items = try [
            item(1, title: "beta", read: 1, total: 1),
            item(2, title: "Alpha", read: 1, total: 1),
            item(3, title: "Done", status: 2),
            item(4, title: "Dropped", read: 1, total: 1),
            item(5, title: "Fresh", unread: 3, read: 0, total: 3),
            item(6, title: "Also done", status: 2),
        ]
        let tracks = [Int64(4): [LibraryTrack(syncID: 2, status: 4, title: "Dropped")]]
        let preview = LibraryUpdatePreview.build(
            items,
            rules: LibraryUpdateRules(restrictions: Self.all),
            tracks: tracks,
            sourceNames: [2: "Source"]
        )
        #expect(preview.willUpdate.map(\.item.manga.title) == ["Alpha", "beta"])
        #expect(preview.skipped.map(\.reason) == [.completed, .trackerFinished, .hasUnread])
        #expect(preview.skipped.first?.entries.map(\.id) == [6, 3])
        #expect(preview.skipped[1].entries.first?.trackStatus == .dropped)
        #expect(preview.summary == "2 will be checked · 4 skipped")
        #expect(preview.willUpdate.first?.sourceName == "Source")

        let searched = preview.matching("done")
        #expect(searched.willUpdate.isEmpty)
        #expect(searched.skipped.map(\.reason) == [.completed])
        #expect(preview.matching("source").willUpdate.count == 2)
        #expect(preview.matching("  ") == preview)
    }

    @Test func skipReasonsLeadToTheirSetting() {
        #expect(LibraryUpdateSkipReason.excludedCategory.settingsRoute?.route == .libraryUpdateCategories)
        #expect(LibraryUpdateSkipReason.notIncluded.settingsRoute?.route == .libraryUpdateCategories)
        #expect(LibraryUpdateSkipReason.trackerFinished.settingsRoute?.route == .librarySettings)
        #expect(LibraryUpdateSkipReason.onlyFetchOnce.settingsRoute == nil)
        #expect(LibraryUpdateSkipReason.trackerFinished.restriction == .trackerFinished)
    }

    // MARK: Settings

    func settings() -> (LibraryUpdateSettings, UserDefaults) {
        let defaults = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!
        return (LibraryUpdateSettings(defaults: defaults), defaults)
    }

    func category(_ id: Int64, _ name: String) -> CategoryRecord {
        var category = CategoryRecord(name: name, order: Int(id))
        category.id = id
        return category
    }

    @Test func categoriesResolveByNameOnThisDevice() {
        let categories = [category(5, "Reading"), category(6, "Done")]
        let keys: Set = ["Reading", LibraryUpdateSettings.defaultCategoryKey, "Deleted"]
        #expect(LibraryUpdateSettings.resolve(keys, categories: categories) == [5, CategoryRecord.defaultID])
    }

    @Test func rulesUseCategoriesOnlyForFullUpdates() {
        let (settings, _) = settings()
        settings.includedCategories = ["Reading"]
        settings.excludedCategories = ["Done"]
        let categories = [category(5, "Reading"), category(6, "Done")]
        let full = settings.rules(restrictions: ["x"], categoryID: nil, categories: categories)
        #expect(full == LibraryUpdateRules(restrictions: ["x"], includedCategories: [5], excludedCategories: [6]))
        let one = settings.rules(restrictions: ["x"], categoryID: 6, categories: categories)
        #expect(one == LibraryUpdateRules(restrictions: ["x"], categoryID: 6))
    }

    @Test func settingsPersistReloadAndFollowRenames() {
        let (settings, defaults) = settings()
        settings.includedCategories = ["Reading", LibraryUpdateSettings.defaultCategoryKey]
        settings.excludedCategories = ["Done"]
        settings.renameCategory(from: "Reading", to: "Current")
        let fresh = LibraryUpdateSettings(defaults: defaults)
        #expect(fresh.includedCategories == ["Current", ""])
        #expect(fresh.excludedCategories == ["Done"])
        // Synced from another device into the defaults.
        defaults.set(["Later"], forKey: LibraryUpdateSettings.Keys.excludedCategories)
        settings.reload()
        #expect(settings.excludedCategories == ["Later"])
        #expect(SyncedSettings.kinds[LibraryUpdateSettings.Keys.includedCategories] == .strings)
        #expect(SyncedSettings.kinds[LibraryUpdateSettings.Keys.excludedCategories] == .strings)
    }

    @Test func summarisesCategories() {
        #expect(LibraryUpdateSettings.summary(included: [], excluded: []) == "All")
        #expect(LibraryUpdateSettings.summary(included: ["", "Reading"], excluded: ["Done"])
            == "Default, Reading; not Done")
    }

    // MARK: Tracker restriction migration

    func preferences(restrictions: Set<String>?) -> AppPreferences {
        let defaults = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!
        if let restrictions {
            defaults.set(restrictions.sorted(), forKey: AppPreferences.Keys.libraryUpdateRestrictions)
        }
        return AppPreferences(defaults: defaults)
    }

    @Test func trackerRestrictionTurnsOnForCompletedSkippers() {
        let completed = UpdateRestriction.completed.rawValue
        let tracker = UpdateRestriction.trackerFinished.rawValue
        let existing = preferences(restrictions: [completed])
        existing.addTrackerRestrictionOnce()
        #expect(existing.libraryUpdateRestrictions == [completed, tracker])
        // Only once: turning it off afterwards sticks.
        existing.libraryUpdateRestrictions.remove(tracker)
        existing.addTrackerRestrictionOnce()
        #expect(existing.libraryUpdateRestrictions == [completed])

        let notSkipping = preferences(restrictions: [UpdateRestriction.hasUnread.rawValue])
        notSkipping.addTrackerRestrictionOnce()
        #expect(!notSkipping.libraryUpdateRestrictions.contains(tracker))

        let fresh = preferences(restrictions: nil)
        fresh.addTrackerRestrictionOnce()
        #expect(fresh.libraryUpdateRestrictions == Self.all)
    }
}
