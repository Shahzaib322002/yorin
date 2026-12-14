import Foundation
import Testing
@testable import Tachiyomi

/// Modern Browse's customization model: section order and visibility, persistence per mode, reset, and reading
/// layouts with ids or values this build doesn't know.
@MainActor
struct BrowseLayoutTests {
    private func defaults() -> UserDefaults {
        UserDefaults(suiteName: "browse-layout-\(UUID().uuidString)")!
    }

    private let mangaDefaults = BrowseSection.defaultOrder(for: .manga)

    @Test func defaultOrderPutsShelvesAtTheirSlot() {
        let available = BrowseSection.fixed(for: .manga) + ["source:1", "source:2"]
        let ordered = BrowseLayoutLogic.ordered(stored: [], available: available, defaults: mangaDefaults)
        #expect(ordered == ["continue", "pinned_sources", "source:1", "source:2", "all_sources"])
    }

    @Test func storedOrderWinsAndNewSectionsFindTheirPlace() throws {
        let stored = ["all_sources", "source:1", "continue", "pinned_sources"]
        // source:2 was installed after the user arranged the page.
        let available = BrowseSection.fixed(for: .manga) + ["source:1", "source:2"]
        let ordered = BrowseLayoutLogic.ordered(stored: stored, available: available, defaults: mangaDefaults)
        #expect(ordered.prefix(2) == ["all_sources", "source:1"])
        #expect(Set(ordered) == Set(available))
        #expect(try #require(ordered.firstIndex(of: "source:2")) < #require(ordered.firstIndex(of: "continue")))
    }

    @Test func unknownStoredIDsAreIgnored() {
        let stored = ["continue", "trending_v0", "source:999", "all_sources", "continue"]
        let available = BrowseSection.fixed(for: .manga)
        let ordered = BrowseLayoutLogic.ordered(stored: stored, available: available, defaults: mangaDefaults)
        // Unplaced sections slot back in where the default order has them.
        #expect(ordered == ["continue", "pinned_sources", "all_sources"])
    }

    @Test func visibilityOverridesDefaults() {
        var layout = BrowseLayout()
        layout.visibility = ["continue": false, "source:2": true]
        let available = BrowseSection.fixed(for: .manga) + ["source:1", "source:2"]
        let visible = BrowseLayoutLogic.visible(layout: layout, available: available, defaults: mangaDefaults) { id in
            // Only source:1 gets a shelf by default.
            BrowseSection.sourceID(of: id) == nil || id == "source:1"
        }
        #expect(visible == ["pinned_sources", "source:1", "source:2", "all_sources"])
    }

    @Test func defaultMangaShelvesPreferPinsThenLastUsed() {
        #expect(BrowseLayoutLogic.defaultMangaShelves(sources: [1, 2, 3, 4], pinned: ["3"], lastUsed: 2) == [3, 2])
        #expect(BrowseLayoutLogic.defaultMangaShelves(sources: [1, 2, 3], pinned: [], lastUsed: -1) == [1, 2])
        #expect(BrowseLayoutLogic.defaultMangaShelves(
            sources: [1, 2, 3, 4, 5],
            pinned: ["1", "2", "3", "4"],
            lastUsed: 5
        ) == [1, 2, 3])
        #expect(BrowseLayoutLogic.defaultMangaShelves(sources: [], pinned: ["1"], lastUsed: 1).isEmpty)
    }

    @Test func storePersistsPerModeAndResets() {
        let defaults = defaults()
        let store = BrowseStyleStore(defaults: defaults)
        #expect(store.style == .traditional)
        #expect(!store.hintDismissed)
        store.style = .modern
        #expect(store.hintDismissed)
        store.update(.manga) { layout in
            layout.order = ["all_sources", "continue"]
            layout.visibility["continue"] = false
            layout.cardStyle = .wide
            layout.coverSize = .large
            layout.showsHero = false
        }
        store.update(.anime) { $0.pinned = ["42"] }

        let reopened = BrowseStyleStore(defaults: defaults)
        #expect(reopened.style == .modern)
        #expect(reopened.layout(for: .manga).order == ["all_sources", "continue"])
        #expect(reopened.layout(for: .manga).visibility == ["continue": false])
        #expect(reopened.layout(for: .manga).cardStyle == .wide)
        #expect(reopened.layout(for: .manga).coverSize == .large)
        #expect(!reopened.layout(for: .manga).showsHero)
        #expect(reopened.layout(for: .anime).pinned == ["42"])
        #expect(reopened.layout(for: .moviesTV) == .default)

        reopened.reset(.manga)
        #expect(reopened.layout(for: .manga) == .default)
        #expect(reopened.layout(for: .anime).pinned == ["42"])
        #expect(BrowseStyleStore(defaults: defaults).layout(for: .manga) == .default)
    }

    @Test func decodingFallsBackForUnknownOrMissingValues() throws {
        let json = Data("""
        {"order":["search","future_section"],"cover_size":"gigantic","card_style":"carousel","hero":false,
         "visibility":{"future_section":true},"extra_key":[1,2,3]}
        """.utf8)
        let layout = try JSONDecoder().decode(BrowseLayout.self, from: json)
        #expect(layout.order == ["search", "future_section"])
        #expect(layout.coverSize == .regular)
        #expect(layout.cardStyle == .coverTitle)
        #expect(!layout.showsHero)
        #expect(layout.latestShelves.isEmpty)
        #expect(layout.pinned.isEmpty)
        #expect(try JSONDecoder().decode(BrowseLayout.self, from: Data("{}".utf8)) == .default)
        // A broken value for one key doesn't lose the others.
        let mixed = try JSONDecoder().decode(BrowseLayout.self, from: Data(#"{"order":5,"hero":false}"#.utf8))
        #expect(mixed.order.isEmpty)
        #expect(!mixed.showsHero)
    }

    @Test func roundTripsThroughJSON() throws {
        var layout = BrowseLayout()
        layout.order = ["a", "b"]
        layout.latestShelves = ["source:2", "source:1"]
        layout.cardStyle = .cover
        let data = try JSONEncoder().encode(layout)
        #expect(try JSONDecoder().decode(BrowseLayout.self, from: data) == layout)
    }

    @Test func pruningDropsGoneIDs() {
        var layout = BrowseLayout()
        layout.order = ["continue", "source:9", "all_sources"]
        layout.visibility = ["source:9": true, "continue": false]
        layout.latestShelves = ["source:9", "source:1"]
        layout.pinned = ["9", "1"]
        let pruned = BrowseLayoutLogic.pruned(
            layout,
            known: Set(BrowseSection.fixed(for: .manga) + ["source:1", "1"])
        )
        #expect(pruned.order == ["continue", "all_sources"])
        #expect(pruned.visibility == ["continue": false])
        #expect(pruned.latestShelves == ["source:1"])
        #expect(pruned.pinned == ["1"])
    }

    @Test func movingAndPinning() {
        let moved = BrowseLayoutLogic.move(["a", "b", "c"], from: IndexSet(integer: 2), to: 0)
        #expect(moved == ["c", "a", "b"])
        #expect(BrowseLayoutLogic.togglePin("x", in: ["a"]) == ["a", "x"])
        #expect(BrowseLayoutLogic.togglePin("a", in: ["a", "x"]) == ["x"])
    }

    @Test func sourceShelfIDs() {
        #expect(BrowseSection.sourceShelf(-42) == "source:-42")
        #expect(BrowseSection.sourceID(of: "source:-42") == -42)
        #expect(BrowseSection.sourceID(of: "trending") == nil)
        for mode in MediaMode.allCases {
            let order = BrowseSection.defaultOrder(for: mode)
            #expect(!order.contains(BrowseSection.search))
            #expect(order.first == BrowseSection.continueReading)
            #expect(order.last == BrowseSection.allSources)
            // Novels have no dynamic shelves on Browse yet.
            #expect(order.contains(BrowseSection.shelves) == (mode != .novels))
            #expect(Set(order).count == order.count)
        }
    }

    @Test func migrationDropsSearchAndRenamesAiringToday() throws {
        let json = Data("""
        {"order":["search","continue","airing_today","trending","schedule"],
         "visibility":{"search":false,"airing_today":false,"genres":false}}
        """.utf8)
        let stored = try JSONDecoder().decode(BrowseLayout.self, from: json)
        let layout = BrowseLayoutLogic.migrated(stored)
        #expect(layout.order == ["continue", "schedule", "trending"])
        #expect(layout.visibility == ["schedule": false, "genres": false])
        #expect(BrowseLayoutLogic.migrated(layout) == layout)

        // The store migrates what it reads.
        let defaults = defaults()
        defaults.set(json, forKey: BrowseStyleStore.Keys.layout(.anime))
        let store = BrowseStyleStore(defaults: defaults)
        #expect(store.layout(for: .anime).order == ["continue", "schedule", "trending"])
        let visible = BrowseLayoutLogic.visible(
            layout: store.layout(for: .anime),
            available: BrowseSection.fixed(for: .anime),
            defaults: BrowseSection.defaultOrder(for: .anime)
        ) { _ in true }
        #expect(!visible.contains("search"))
        #expect(!visible.contains("schedule"))
        #expect(visible.first == "continue")
    }

    @Test func hintWaitsForTheThirdVisitAndADay() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let old = now.addingTimeInterval(-3 * 86400)
        func shows(
            style: BrowseStyle = .traditional,
            dismissed: Bool = false,
            visits: Int = 3,
            shownAt: Int = 0,
            installed: Date? = old
        ) -> Bool {
            BrowseLayoutLogic.showsHint(
                style: style, dismissed: dismissed, visits: visits, shownAtVisit: shownAt, installedAt: installed,
                now: now
            )
        }
        #expect(!shows(visits: 1))
        #expect(!shows(visits: 2))
        #expect(shows(visits: 3))
        #expect(shows(visits: 7))
        #expect(!shows(installed: now.addingTimeInterval(-3600)))
        #expect(shows(installed: nil))
        #expect(!shows(style: .modern))
        #expect(!shows(dismissed: true))
        #expect(shows(visits: 4, shownAt: 4))
        #expect(!shows(visits: 5, shownAt: 4))
    }

    @Test func hintShowsDuringOneVisitOnly() {
        let store = BrowseStyleStore(defaults: defaults())
        store.installedAt = .distantPast
        store.recordVisit()
        #expect(store.visits == 1)
        store.recordVisit()
        #expect(store.visits == 1)
        // Two more launches.
        let defaults = defaults()
        defaults.set(2, forKey: BrowseStyleStore.Keys.visits)
        let third = BrowseStyleStore(defaults: defaults)
        third.installedAt = .distantPast
        third.recordVisit()
        #expect(third.showsHint)
        third.hintShown()
        #expect(third.showsHint)
        let fourth = BrowseStyleStore(defaults: defaults)
        fourth.installedAt = .distantPast
        fourth.recordVisit()
        #expect(fourth.hintDismissed)
        #expect(!fourth.showsHint)
    }

    @Test func languageBadgesOnlyForSharedNames() {
        let badges = BrowseLayoutLogic.languageBadges([
            SourceTileItem(id: "1", name: "Pepper&Carrot", lang: "en"), SourceTileItem(
                id: "2",
                name: "Pepper&Carrot",
                lang: "fr"
            ), SourceTileItem(id: "3", name: "MangaDex", lang: "all"),
            SourceTileItem(id: "4", name: "pepper&carrot", lang: "all"), SourceTileItem(
                id: "5",
                name: "Solo",
                lang: "en"
            ), SourceTileItem(id: "6", name: "Solo", lang: nil),
        ])
        // "6" shares a name too but has no language to show.
        #expect(badges == ["1": "EN", "2": "FR", "4": "MULTI", "5": "EN"])
    }

    @Test func scheduleIsTodayThenTheWeek() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        calendar.locale = Locale(identifier: "en_US_POSIX")
        // Wednesday 2027-01-13 12:00 UTC.
        let now = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 13, hour: 12)))
        func entry(_ id: Int, hours: Double) -> AiringEntry {
            AiringEntry(
                id: id,
                episode: id,
                airingAt: now.addingTimeInterval(hours * 3600),
                media: CatalogMedia(id: id)
            )
        }
        let entries = [
            entry(1, hours: 30), // Thursday 18:00
            entry(2, hours: -3), // aired this morning
            entry(3, hours: 2), // today 14:00
            entry(4, hours: -0.2), // live
            entry(5, hours: 76), // Saturday 16:00
        ]
        let slots = BrowseScheduleLogic.slots(entries, now: now, calendar: calendar)
        #expect(slots.map(\.entry.id) == [4, 3, 1, 5])
        #expect(slots[0].badge == "LIVE")
        #expect(slots[0].isLive)
        #expect(slots[1].badge.hasPrefix("in 2h"))
        #expect(slots[2].badge.hasPrefix("Tomorrow"))
        #expect(slots[3].badge.hasPrefix("Sat"))
    }
}
