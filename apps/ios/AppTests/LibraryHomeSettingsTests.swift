import Foundation
import Testing
@testable import Tachiyomi

/// Settings → Library: "Show Arena on Library" and "Show Cards button on Library", and the hub.
struct LibraryHomeSettingsTests {
    private func defaults() -> UserDefaults {
        let name = "library-home-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func bothAreOnByDefaultAndPersist() {
        let store = defaults()
        #expect(LibraryHomeSettings.showsArena(store))
        #expect(LibraryHomeSettings.showsCardsButton(store))
        store.set(false, forKey: LibraryHomeSettings.arenaKey)
        #expect(!LibraryHomeSettings.showsArena(store))
        #expect(LibraryHomeSettings.showsCardsButton(store))
        store.set(false, forKey: LibraryHomeSettings.cardsKey)
        #expect(!LibraryHomeSettings.showsCardsButton(store))
        store.set(true, forKey: LibraryHomeSettings.arenaKey)
        #expect(LibraryHomeSettings.showsArena(store))
        #expect(LibraryHomeSettings.arenaKey != LibraryHomeSettings.cardsKey)
    }

    @Test func cardsSectionIsOnByDefaultAndSeparateFromTheButton() {
        let store = defaults()
        #expect(LibraryHomeSettings.showsCardsSection(store))
        store.set(false, forKey: LibraryHomeSettings.cardsKey)
        #expect(LibraryHomeSettings.showsCardsSection(store))
        store.set(false, forKey: LibraryHomeSettings.cardsSectionKey)
        #expect(!LibraryHomeSettings.showsCardsSection(store))
        #expect(LibraryHomeSettings.cardsSectionKey != LibraryHomeSettings.cardsKey)
        #expect(LibraryHomeSettings.cardsSectionKey != LibraryHomeSettings.arenaKey)
    }

    @Test func cardsSectionShowsLatestOwnCardsWhenOn() {
        #expect(CardsLibraryStrip.shows(enabled: true, configured: true, narrowed: false))
        #expect(!CardsLibraryStrip.shows(enabled: false, configured: true, narrowed: false))
        #expect(!CardsLibraryStrip.shows(enabled: true, configured: false, narrowed: false))
        #expect(!CardsLibraryStrip.shows(enabled: true, configured: true, narrowed: true))
        let cards = [
            ShioriCardsTests.card("old", owner: "me", minutesAgo: 60),
            ShioriCardsTests.card("new", owner: "me"),
            ShioriCardsTests.card("mid", owner: "me", minutesAgo: 10),
            ShioriCardsTests.card("theirs", owner: "anna", minutesAgo: 1),
        ]
        #expect(CardsLibraryStrip.recent(cards, me: "me").map(\.id) == ["new", "mid", "old"])
        #expect(CardsLibraryStrip.recent(cards, me: "me", limit: 2).map(\.id) == ["new", "mid"])
        // Until the Friends player is known there is no "mine": the row stays hidden.
        #expect(CardsLibraryStrip.recent(cards, me: nil).isEmpty)
        #expect(CardsLibraryStrip.recent(cards, me: "anna").map(\.id) == ["theirs"])
    }

    @Test func hubShowsFriendsPullsNewestFirst() {
        let cards = [
            ShioriCardsTests.card("mine", owner: "me"),
            ShioriCardsTests.card("old", owner: "riku", minutesAgo: 30),
            ShioriCardsTests.card("new", owner: "anna", series: "Solo Leveling"),
        ]
        #expect(CardsHub.friendsPulls(cards, me: "me").map(\.id) == ["new", "old"])
        #expect(CardsHub.friendsPulls(cards, me: "me", limit: 1).map(\.id) == ["new"])
        #expect(CardsHub.summary(cards) == "3 cards · 2 series")
        #expect(CardsHub.summary([cards[0]]) == "1 card · 1 series")
    }
}
