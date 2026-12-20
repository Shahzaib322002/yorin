import MediaCore
import SwiftUI

/// The Anime or Movies & TV library's Display settings, one set per mode (`MediaLibraryDisplaySettings` keys). The
/// library and its Display sheet both read them, so a change shows at once.
struct MediaLibraryDisplayPrefs: DynamicProperty {
    @AppStorage private var sortRaw: String
    @AppStorage var reversed: Bool
    @AppStorage var continueWatching: Bool
    @AppStorage var counts: Bool
    @AppStorage private var layoutRaw: String
    @AppStorage var gridSize: Double
    @AppStorage var unwatchedBadge: Bool
    @AppStorage var downloadedBadge: Bool
    @AppStorage var languageBadge: Bool
    @AppStorage private var categoryLayoutRaw: String

    init(mode: MediaMode) {
        Self.prepare()
        func key(_ setting: MediaLibraryDisplaySettings.Setting) -> String {
            MediaLibraryDisplaySettings.key(setting, mode: mode.rawValue)
        }
        _sortRaw = AppStorage(wrappedValue: MediaLibrarySort.lastWatched.rawValue, key(.sort))
        _reversed = AppStorage(wrappedValue: false, key(.reversed))
        _continueWatching = AppStorage(wrappedValue: true, key(.continueWatching))
        _counts = AppStorage(wrappedValue: true, key(.counts))
        _layoutRaw = AppStorage(wrappedValue: MediaLibraryLayout.comfortableGrid.rawValue, key(.layout))
        _gridSize = AppStorage(wrappedValue: MediaLibraryDisplaySettings.defaultGridSize, key(.gridSize))
        // The new-episode count is what the posters showed before the badges had settings.
        _unwatchedBadge = AppStorage(wrappedValue: true, key(.unwatchedBadge))
        _downloadedBadge = AppStorage(wrappedValue: false, key(.downloadedBadge))
        _languageBadge = AppStorage(wrappedValue: false, key(.languageBadge))
        _categoryLayoutRaw = AppStorage(wrappedValue: MediaLibraryCategoryLayout.tabs.rawValue, key(.categoryLayout))
    }

    /// The old global values become each mode's starting values, once per launch.
    private static let migrated: Void = MediaLibraryDisplaySettings.migrate(
        modes: [MediaMode.anime.rawValue, MediaMode.moviesTV.rawValue]
    )

    private static func prepare() {
        _ = migrated
    }

    var sort: MediaLibrarySort {
        get { MediaLibrarySort(rawValue: sortRaw) ?? .lastWatched }
        nonmutating set { sortRaw = newValue.rawValue }
    }

    var layout: MediaLibraryLayout {
        get { MediaLibraryLayout(rawValue: layoutRaw) ?? .comfortableGrid }
        nonmutating set { layoutRaw = newValue.rawValue }
    }

    var categoryLayout: MediaLibraryCategoryLayout {
        get { MediaLibraryCategoryLayout(rawValue: categoryLayoutRaw) ?? .tabs }
        nonmutating set { categoryLayoutRaw = newValue.rawValue }
    }
}
