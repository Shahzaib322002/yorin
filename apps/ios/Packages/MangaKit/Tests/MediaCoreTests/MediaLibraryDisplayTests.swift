import Foundation
import Testing
@testable import MediaCore

struct MediaLibraryDisplayTests {
    private struct Row: Equatable {
        var title: String
        var lastSeen: Int64 = 0
        var added: Int64 = 0
        var new = 0
        var unseen = 0
    }

    private let rows = [
        Row(title: "Bleach", lastSeen: 5, added: 1, new: 0, unseen: 9),
        Row(title: "akira", lastSeen: 9, added: 3, new: 2, unseen: 1),
        Row(title: "Clannad", lastSeen: 9, added: 2, new: 2, unseen: 4),
    ]

    private func sort(_ sort: MediaLibrarySort, reversed: Bool = false) -> [String] {
        sort.sorted(rows, reversed: reversed) {
            .init(title: $0.title, lastSeen: $0.lastSeen, dateAdded: $0.added, newEpisodes: $0.new, unseen: $0.unseen)
        }.map(\.title)
    }

    @Test func eachSortOrdersItsField() {
        #expect(sort(.title) == ["akira", "Bleach", "Clannad"])
        #expect(sort(.lastWatched) == ["akira", "Clannad", "Bleach"])
        #expect(sort(.dateAdded) == ["akira", "Clannad", "Bleach"])
        #expect(sort(.newEpisodes) == ["akira", "Clannad", "Bleach"])
        #expect(sort(.unwatched) == ["Bleach", "Clannad", "akira"])
    }

    @Test func reverseFlipsTheOrder() {
        #expect(sort(.unwatched, reversed: true) == ["akira", "Clannad", "Bleach"])
        #expect(sort(.title, reversed: true) == ["Clannad", "Bleach", "akira"])
    }

    @Test func oldGlobalValuesStartBothModes() throws {
        let suite = "MediaLibraryDisplayTests.migrate"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("title", forKey: "pref_media_library_sort")
        defaults.set(false, forKey: "pref_media_library_continue")
        // Anime already has its own value: it is kept.
        defaults.set("dateAdded", forKey: MediaLibraryDisplaySettings.key(.sort, mode: "anime"))

        MediaLibraryDisplaySettings.migrate(defaults: defaults, modes: ["anime", "moviesTV"])
        MediaLibraryDisplaySettings.migrate(defaults: defaults, modes: ["anime", "moviesTV"])

        #expect(defaults.string(forKey: MediaLibraryDisplaySettings.key(.sort, mode: "anime")) == "dateAdded")
        #expect(defaults.string(forKey: MediaLibraryDisplaySettings.key(.sort, mode: "moviesTV")) == "title")
        #expect(defaults
            .object(forKey: MediaLibraryDisplaySettings.key(.continueWatching, mode: "anime")) as? Bool == false)
        #expect(defaults.object(forKey: MediaLibraryDisplaySettings.key(.counts, mode: "anime")) == nil)

        // The modes change separately afterwards.
        defaults.set("lastWatched", forKey: MediaLibraryDisplaySettings.key(.sort, mode: "moviesTV"))
        MediaLibraryDisplaySettings.migrate(defaults: defaults, modes: ["anime", "moviesTV"])
        #expect(defaults.string(forKey: MediaLibraryDisplaySettings.key(.sort, mode: "moviesTV")) == "lastWatched")
    }

    @Test func itemsPerRowFollowsTheGridSize() {
        #expect(MediaLibraryDisplaySettings.itemsPerRow(gridSize: 1, width: 358) == 2)
        #expect(MediaLibraryDisplaySettings.itemsPerRow(gridSize: 0.6, width: 358) == 4)
        #expect(MediaLibraryDisplaySettings.itemsPerRow(gridSize: 2, width: 358) == 1)
        #expect(MediaLibraryDisplaySettings.itemsPerRow(gridSize: 1, width: 0) == 1)
    }

    @Test func layoutsAndKeys() {
        #expect(MediaLibraryLayout.allCases.filter(\.isGrid).count == 3)
        #expect(MediaLibraryDisplaySettings.key(.layout, mode: "moviesTV") == "pref_media_library_layout_moviesTV")
    }
}
