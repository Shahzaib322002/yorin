import Foundation
import Observation
import SwiftUI

/// App-wide settings. Mirrors J2K's `PreferencesHelper`; keys and value encodings are J2K's so
/// they line up when restoring preferences from an Android backup.
@MainActor
@Observable
final class AppPreferences {
    enum NightMode: Int, CaseIterable, Identifiable {
        // Raw values are AppCompatDelegate's MODE_NIGHT_* constants, as J2K stores them.
        case system = -1
        case light = 1
        case dark = 2

        var id: Int {
            rawValue
        }

        var title: String {
            switch self {
            case .system: "Follow system"
            case .light: "Light"
            case .dark: "Dark"
            }
        }

        var colorScheme: ColorScheme? {
            switch self {
            case .system: nil
            case .light: .light
            case .dark: .dark
            }
        }
    }

    @ObservationIgnored let defaults: UserDefaults

    // MARK: Appearance

    var nightMode: NightMode {
        didSet { defaults.set(nightMode.rawValue, forKey: Keys.nightMode) }
    }

    var lightTheme: AppTheme {
        didSet { defaults.set(lightTheme.rawValue, forKey: Keys.lightTheme) }
    }

    var darkTheme: AppTheme {
        didSet { defaults.set(darkTheme.rawValue, forKey: Keys.darkTheme) }
    }

    /// Pure black backgrounds in dark mode.
    var amoledDark: Bool {
        didSet { defaults.set(amoledDark, forKey: Keys.amoledDark) }
    }

    /// Pauses reading history, as J2K's incognito mode.
    var incognitoMode: Bool {
        didSet { defaults.set(incognitoMode, forKey: Keys.incognitoMode) }
    }

    // MARK: Browse

    /// Source IDs pinned to the top of Browse.
    var pinnedSources: Set<String> {
        didSet { defaults.set(pinnedSources.sorted(), forKey: Keys.pinnedSources) }
    }

    var hiddenSources: Set<String> {
        didSet { defaults.set(hiddenSources.sorted(), forKey: Keys.hiddenSources) }
    }

    /// The source opened most recently, or -1.
    var lastUsedSource: Int64 {
        didSet { defaults.set(lastUsedSource, forKey: Keys.lastUsedSource) }
    }

    /// Languages whose sources and extensions are shown.
    var enabledLanguages: Set<String> {
        didSet { defaults.set(enabledLanguages.sorted(), forKey: Keys.enabledLanguages) }
    }

    /// Show source listings as a list instead of a grid.
    var browseAsList: Bool {
        didSet { defaults.set(browseAsList, forKey: Keys.browseAsList) }
    }

    /// Global search only searches pinned sources.
    var onlySearchPinned: Bool {
        didSet { defaults.set(onlySearchPinned, forKey: Keys.onlySearchPinned) }
    }

    /// Extension repository index URLs.
    var extensionRepositories: [String] {
        didSet { defaults.set(extensionRepositories, forKey: Keys.extensionRepositories) }
    }

    // MARK: Library

    var libraryLayout: LibraryLayout {
        didSet { defaults.set(libraryLayout.rawValue, forKey: Keys.libraryLayout) }
    }

    /// J2K's grid size slider; 1 is the default size, larger means bigger covers.
    var gridSize: Double {
        didSet { defaults.set(gridSize, forKey: Keys.gridSize) }
    }

    var uniformGrid: Bool {
        didSet { defaults.set(uniformGrid, forKey: Keys.uniformGrid) }
    }

    var unreadBadge: UnreadBadge {
        didSet { defaults.set(unreadBadge.rawValue, forKey: Keys.unreadBadge) }
    }

    var downloadBadge: Bool {
        didSet { defaults.set(downloadBadge, forKey: Keys.downloadBadge) }
    }

    /// Show every category in one scrolling list, as J2K's default.
    var showAllCategories: Bool {
        didSet { defaults.set(showAllCategories, forKey: Keys.showAllCategories) }
    }

    /// With every category in one list off: only the selected category's title instead of the pills. A
    /// display preference of this device, not synced; `showAllCategories` keeps syncing the rest.
    var categoryTitleOnly: Bool {
        didSet { defaults.set(categoryTitleOnly, forKey: Keys.categoryTitleOnly) }
    }

    /// Settings › Library › Category layout, stored as `showAllCategories` and `categoryTitleOnly`.
    var categoryLayout: LibraryCategoryLayout {
        get { showAllCategories ? .sections : categoryTitleOnly ? .titleOnly : .tabs }
        set {
            showAllCategories = newValue == .sections
            if newValue != .sections {
                categoryTitleOnly = newValue == .titleOnly
            }
        }
    }

    /// Settings › Library › Category header; a display preference of this device, not synced.
    var categoryHeaderBehaviour: LibraryCategoryHeaderBehaviour {
        didSet { defaults.set(categoryHeaderBehaviour.rawValue, forKey: Keys.categoryHeader) }
    }

    var collapsedCategories: Set<String> {
        didSet { defaults.set(collapsedCategories.sorted(), forKey: Keys.collapsedCategories) }
    }

    var categoryItemCounts: Bool {
        didSet { defaults.set(categoryItemCounts, forKey: Keys.categoryItemCounts) }
    }

    var librarySort: LibrarySort {
        didSet { defaults.set(librarySort.rawValue, forKey: Keys.librarySort) }
    }

    var librarySortAscending: Bool {
        didSet { defaults.set(librarySortAscending, forKey: Keys.librarySortAscending) }
    }

    /// Library filters: 0 off, 1 include, 2 exclude, as J2K stores them.
    var filterUnread: Int {
        didSet { defaults.set(filterUnread, forKey: Keys.filterUnread) }
    }

    var filterDownloaded: Int {
        didSet { defaults.set(filterDownloaded, forKey: Keys.filterDownloaded) }
    }

    var filterCompleted: Int {
        didSet { defaults.set(filterCompleted, forKey: Keys.filterCompleted) }
    }

    var filterTracked: Int {
        didSet { defaults.set(filterTracked, forKey: Keys.filterTracked) }
    }

    var filterBookmarked: Int {
        didSet { defaults.set(filterBookmarked, forKey: Keys.filterBookmarked) }
    }

    /// Series type filter: 0 off, else J2K's `Manga.TYPE_*` (1 manga, 2 manhwa, 3 manhua, 4 comic).
    var filterMangaType: Int {
        didSet { defaults.set(filterMangaType, forKey: Keys.filterMangaType) }
    }

    var hideStartReadingButton: Bool {
        didSet { defaults.set(hideStartReadingButton, forKey: Keys.hideStartReadingButton) }
    }

    // MARK: Reader

    /// Reading mode for manga without their own (J2K default: right to left).
    var defaultReadingMode: ReadingMode {
        didSet { defaults.set(defaultReadingMode.rawValue, forKey: Keys.defaultReadingMode) }
    }

    var readerBackground: ReaderBackground {
        didSet { defaults.set(readerBackground.rawValue, forKey: Keys.readerBackground) }
    }

    var showPageNumber: Bool {
        didSet { defaults.set(showPageNumber, forKey: Keys.showPageNumber) }
    }

    var keepScreenOn: Bool {
        didSet { defaults.set(keepScreenOn, forKey: Keys.keepScreenOn) }
    }

    /// Pages loaded ahead of the one being read.
    var readerPreloadSize: Int {
        didSet { defaults.set(readerPreloadSize, forKey: Keys.readerPreloadSize) }
    }

    var pagerNavigation: TapNavigation {
        didSet { defaults.set(pagerNavigation.rawValue, forKey: Keys.pagerNavigation) }
    }

    var webtoonNavigation: TapNavigation {
        didSet { defaults.set(webtoonNavigation.rawValue, forKey: Keys.webtoonNavigation) }
    }

    /// Stored as J2K's `TappingInvertMode` name.
    var invertTapping: TappingInvert {
        didSet { defaults.set(invertTapping.rawValue, forKey: Keys.invertTapping) }
    }

    /// Side padding of the long strip reader, in percent of the width.
    var webtoonSidePadding: Int {
        didSet { defaults.set(webtoonSidePadding, forKey: Keys.webtoonSidePadding) }
    }

    // MARK: Reader display (slider, title bar, tap zones overlay)

    /// Slider placement, web page button, tap zones on open, and J2K's once-per-viewer new-user zones.
    var readerSliderPlacement: ReaderSliderPlacement {
        didSet { defaults.set(readerSliderPlacement.rawValue, forKey: Keys.sliderPlacement) }
    }

    var readerShowWebButton: Bool {
        didSet { defaults.set(readerShowWebButton, forKey: Keys.readerShowWebButton) }
    }

    var readerShowTapZonesOnOpen: Bool {
        didSet { defaults.set(readerShowTapZonesOnOpen, forKey: Keys.readerShowTapZonesOnOpen) }
    }

    var showNavigationOverlayNewUser: Bool {
        didSet { defaults.set(showNavigationOverlayNewUser, forKey: Keys.showNavigationOverlayNewUser) }
    }

    var showNavigationOverlayNewUserWebtoon: Bool {
        didSet { defaults.set(showNavigationOverlayNewUserWebtoon, forKey: Keys.overlayNewUserWebtoon) }
    }

    // MARK: Library updates and downloads

    /// Hours between automatic library updates; 0 means manual only. J2K default 24.
    var libraryUpdateInterval: Int {
        didSet { defaults.set(libraryUpdateInterval, forKey: Keys.libraryUpdateInterval) }
    }

    /// New-episode notifications for Movies & TV library updates (on by default). Automatic updates still run on
    /// `libraryUpdateInterval`; turning this off only stops the notifications, so setting manga updates to Never no
    /// longer silently kills media notifications — and media notifications can be stopped without touching the
    /// schedule.
    var mediaUpdateNotifications: Bool {
        didSet { defaults.set(mediaUpdateNotifications, forKey: Keys.mediaUpdateNotifications) }
    }

    /// Manga skipped by updates (J2K's MANGA_* restriction values).
    var libraryUpdateRestrictions: Set<String> {
        didSet { defaults.set(libraryUpdateRestrictions.sorted(), forKey: Keys.libraryUpdateRestrictions) }
    }

    /// Device conditions for automatic updates (J2K's DEVICE_* values, "wifi" by default).
    var libraryUpdateDeviceRestrictions: Set<String> {
        didSet { defaults.set(libraryUpdateDeviceRestrictions.sorted(), forKey: Keys.libraryUpdateDeviceRestrictions) }
    }

    var libraryUpdateOnlyOnWiFi: Bool {
        get { libraryUpdateDeviceRestrictions.contains("wifi") }
        set {
            if newValue {
                libraryUpdateDeviceRestrictions.insert("wifi")
            } else {
                libraryUpdateDeviceRestrictions.remove("wifi")
            }
        }
    }

    /// Also refresh details and covers during updates (J2K's "refresh covers too", on by default).
    var libraryUpdateRefreshDetails: Bool {
        didSet { defaults.set(libraryUpdateRefreshDetails, forKey: Keys.libraryUpdateRefreshDetails) }
    }

    var downloadNewChapters: Bool {
        didSet { defaults.set(downloadNewChapters, forKey: Keys.downloadNewChapters) }
    }

    /// J2K's "remove after read": -1 off, 0 the chapter just read, 1 the one before it, and so on.
    var removeAfterReadSlots: Int {
        didSet { defaults.set(removeAfterReadSlots, forKey: Keys.removeAfterReadSlots) }
    }

    var removeAfterMarkedAsRead: Bool {
        didSet { defaults.set(removeAfterMarkedAsRead, forKey: Keys.removeAfterMarkedAsRead) }
    }

    var lastLibraryUpdate: Double {
        didSet { defaults.set(lastLibraryUpdate, forKey: Keys.lastLibraryUpdate) }
    }

    // MARK: General and security

    /// Tab the app opens on: 0 Library, 1 Recents, 2 Browse.
    var startingTab: Int {
        didSet { defaults.set(startingTab, forKey: Keys.startingTab) }
    }

    /// Date pattern for chapter dates; empty uses the system format.
    var dateFormat: String {
        didSet { defaults.set(dateFormat, forKey: Keys.dateFormat) }
    }

    /// Lock the app with Face ID / Touch ID / passcode.
    var useBiometrics: Bool {
        didSet { defaults.set(useBiometrics, forKey: Keys.useBiometrics) }
    }

    /// Minutes in the background before locking again; 0 always, -1 never.
    var lockAfter: Int {
        didSet { defaults.set(lockAfter, forKey: Keys.lockAfter) }
    }

    var secureScreen: SecureScreenMode {
        didSet { defaults.set(secureScreen.rawValue, forKey: Keys.secureScreen) }
    }

    // One line per stored setting; Swift needs them all assigned here before `self` is usable.
    // swiftlint:disable:next function_body_length
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func set(_ key: String) -> Set<String>? {
            defaults.stringArray(forKey: key).map(Set.init)
        }
        nightMode = NightMode(rawValue: defaults.object(forKey: Keys.nightMode) as? Int ?? -1) ?? .system
        lightTheme = defaults.string(forKey: Keys.lightTheme).flatMap(AppTheme.init(rawValue:)) ?? .tachiyomi
        darkTheme = defaults.string(forKey: Keys.darkTheme).flatMap(AppTheme.init(rawValue:)) ?? .tachiyomi
        amoledDark = defaults.bool(forKey: Keys.amoledDark)
        incognitoMode = defaults.bool(forKey: Keys.incognitoMode)

        pinnedSources = set(Keys.pinnedSources) ?? []
        hiddenSources = set(Keys.hiddenSources) ?? []
        lastUsedSource = defaults.object(forKey: Keys.lastUsedSource) as? Int64 ?? -1
        enabledLanguages = set(Keys.enabledLanguages) ?? Self.defaultLanguages()
        browseAsList = defaults.bool(forKey: Keys.browseAsList)
        onlySearchPinned = defaults.bool(forKey: Keys.onlySearchPinned)
        // No repository is built in; `adoptImplicitRepositories` keeps the old built-in one for those using it.
        extensionRepositories = defaults.stringArray(forKey: Keys.extensionRepositories) ?? []

        libraryLayout = LibraryLayout(rawValue: defaults.object(forKey: Keys.libraryLayout) as? Int ?? 2)
            ?? .comfortableGrid
        gridSize = defaults.object(forKey: Keys.gridSize) as? Double ?? 1
        uniformGrid = defaults.object(forKey: Keys.uniformGrid) as? Bool ?? true
        unreadBadge = UnreadBadge(rawValue: defaults.object(forKey: Keys.unreadBadge) as? Int ?? 2) ?? .count
        downloadBadge = defaults.bool(forKey: Keys.downloadBadge)
        showAllCategories = defaults.object(forKey: Keys.showAllCategories) as? Bool ?? true
        categoryTitleOnly = defaults.bool(forKey: Keys.categoryTitleOnly)
        categoryHeaderBehaviour = LibraryCategoryHeaderBehaviour(stored: defaults.string(forKey: Keys.categoryHeader))
            ?? .stick
        collapsedCategories = set(Keys.collapsedCategories) ?? []
        categoryItemCounts = defaults.object(forKey: Keys.categoryItemCounts) as? Bool ?? true
        librarySort = LibrarySort(rawValue: defaults.integer(forKey: Keys.librarySort)) ?? .title
        librarySortAscending = defaults.object(forKey: Keys.librarySortAscending) as? Bool ?? true
        filterUnread = defaults.integer(forKey: Keys.filterUnread)
        filterDownloaded = defaults.integer(forKey: Keys.filterDownloaded)
        filterCompleted = defaults.integer(forKey: Keys.filterCompleted)
        filterTracked = defaults.integer(forKey: Keys.filterTracked)
        filterBookmarked = defaults.integer(forKey: Keys.filterBookmarked)
        filterMangaType = defaults.integer(forKey: Keys.filterMangaType)
        hideStartReadingButton = defaults.bool(forKey: Keys.hideStartReadingButton)

        defaultReadingMode = ReadingMode(rawValue: defaults.object(forKey: Keys.defaultReadingMode) as? Int ?? 2)
            ?? .rightToLeft
        readerBackground = ReaderBackground(rawValue: defaults.object(forKey: Keys.readerBackground) as? Int ?? 2)
            ?? .smartPage
        showPageNumber = defaults.object(forKey: Keys.showPageNumber) as? Bool ?? true
        keepScreenOn = defaults.object(forKey: Keys.keepScreenOn) as? Bool ?? true
        readerPreloadSize = defaults.object(forKey: Keys.readerPreloadSize) as? Int ?? 6
        pagerNavigation = TapNavigation(rawValue: defaults.integer(forKey: Keys.pagerNavigation)) ?? .default
        webtoonNavigation = TapNavigation(rawValue: defaults.integer(forKey: Keys.webtoonNavigation)) ?? .default
        invertTapping = defaults.string(forKey: Keys.invertTapping).flatMap(TappingInvert.init(rawValue:)) ?? .none
        webtoonSidePadding = defaults.integer(forKey: Keys.webtoonSidePadding)
        readerSliderPlacement = ReaderSliderPlacement(rawValue: defaults.string(forKey: Keys.sliderPlacement) ?? "") ??
            .bottom
        readerShowWebButton = defaults.bool(forKey: Keys.readerShowWebButton)
        readerShowTapZonesOnOpen = defaults.bool(forKey: Keys.readerShowTapZonesOnOpen)
        showNavigationOverlayNewUser = defaults.object(forKey: Keys.showNavigationOverlayNewUser) as? Bool ?? true
        showNavigationOverlayNewUserWebtoon = defaults.object(forKey: Keys.overlayNewUserWebtoon) as? Bool ?? true

        libraryUpdateInterval = defaults.object(forKey: Keys.libraryUpdateInterval) as? Int ?? 24
        mediaUpdateNotifications = defaults.object(forKey: Keys.mediaUpdateNotifications) as? Bool ?? true
        libraryUpdateRestrictions = set(Keys.libraryUpdateRestrictions) ??
            Set(UpdateRestriction.allCases.map(\.rawValue))
        libraryUpdateDeviceRestrictions = set(Keys.libraryUpdateDeviceRestrictions) ?? ["wifi"]
        libraryUpdateRefreshDetails = defaults.object(forKey: Keys.libraryUpdateRefreshDetails) as? Bool ?? true
        downloadNewChapters = defaults.bool(forKey: Keys.downloadNewChapters)
        removeAfterReadSlots = defaults.object(forKey: Keys.removeAfterReadSlots) as? Int ?? -1
        removeAfterMarkedAsRead = defaults.bool(forKey: Keys.removeAfterMarkedAsRead)
        lastLibraryUpdate = defaults.double(forKey: Keys.lastLibraryUpdate)

        startingTab = defaults.integer(forKey: Keys.startingTab)
        dateFormat = defaults.string(forKey: Keys.dateFormat) ?? ""
        useBiometrics = defaults.bool(forKey: Keys.useBiometrics)
        lockAfter = defaults.integer(forKey: Keys.lockAfter)
        secureScreen = defaults.string(forKey: Keys.secureScreen)
            .flatMap(SecureScreenMode.init(rawValue:)) ?? .incognito
    }

    /// One-time migration from the built-in repository. Older versions used one whenever no list was saved;
    /// now there is none. If nothing was ever saved, the repositories the installed extensions came from are
    /// written down once, so they keep updating; a new install saves an empty list. Never removes anything.
    func adoptImplicitRepositories(installedFrom repositories: [URL]) {
        guard defaults.object(forKey: Keys.extensionRepositories) == nil else { return }
        var seen = Set<String>()
        extensionRepositories = repositories.map(\.absoluteString).filter { seen.insert($0).inserted }
    }

    /// J2K enables "all" plus the device language by default.
    static func defaultLanguages(_ preferred: [String] = Locale.preferredLanguages) -> Set<String> {
        var languages: Set = ["all", "en"]
        if let first = preferred.first?.split(separator: "-").first {
            languages.insert(String(first))
        }
        return languages
    }

    func togglePinned(_ sourceID: Int64) {
        let key = String(sourceID)
        if pinnedSources.contains(key) {
            pinnedSources.remove(key)
        } else {
            pinnedSources.insert(key)
        }
    }

    /// J2K's preference keys (`PreferenceKeys.kt` and `PreferencesHelper.kt`).
    enum Keys {
        static let nightMode = "night_mode"
        static let lightTheme = "light_theme"
        static let darkTheme = "dark_theme"
        static let amoledDark = "pref_theme_dark_amoled_key"
        static let incognitoMode = "incognito_mode"

        static let pinnedSources = "pinned_catalogues"
        static let hiddenSources = "hidden_catalogues"
        static let lastUsedSource = "last_catalogue_source"
        static let enabledLanguages = "source_languages"
        static let browseAsList = "pref_display_catalogue_as_list"
        static let onlySearchPinned = "only_search_pinned"
        static let extensionRepositories = "extension_repos"

        static let libraryLayout = "pref_display_library_layout"
        static let gridSize = "grid_size_float"
        static let uniformGrid = "uniform_grid"
        static let unreadBadge = "unread_badge_type"
        static let downloadBadge = "display_download_badge"
        static let showAllCategories = "show_all_categories"
        static let categoryTitleOnly = "library_category_title_only"
        static let categoryHeader = "library_category_header"
        static let collapsedCategories = "collapsed_categories"
        static let categoryItemCounts = "display_number_of_items"
        static let librarySort = "library_sorting_mode"
        static let librarySortAscending = "library_sorting_ascending"
        static let filterUnread = "pref_filter_unread_key"
        static let filterDownloaded = "pref_filter_downloaded_key"
        static let filterCompleted = "pref_filter_completed_key"
        static let filterTracked = "pref_filter_tracked_key"
        static let filterBookmarked = "pref_filter_bookmarked_key"
        static let filterMangaType = "pref_filter_manga_type_key"
        static let hideStartReadingButton = "hide_reading_button"

        static let defaultReadingMode = "pref_default_reading_mode_key"
        static let readerBackground = "pref_reader_theme_key"
        static let showPageNumber = "pref_show_page_number_key"
        static let keepScreenOn = "pref_keep_screen_on_key"
        static let readerPreloadSize = "preload_size"
        static let pagerNavigation = "reader_navigation_mode_pager"
        static let webtoonNavigation = "reader_navigation_mode_webtoon"
        static let invertTapping = "reader_tapping_inverted"
        static let webtoonSidePadding = "webtoon_side_padding"
        static let sliderPlacement = "reader_slider_placement"
        static let readerShowWebButton = "reader_show_web_button"
        static let readerShowTapZonesOnOpen = "reader_show_tap_zones_on_open"
        static let showNavigationOverlayNewUser = "reader_navigation_overlay_new_user"
        static let overlayNewUserWebtoon = "reader_navigation_overlay_new_user_webtoon"

        static let libraryUpdateInterval = "pref_library_update_interval_key"
        static let mediaUpdateNotifications = "media_update_notifications"
        static let libraryUpdateRestrictions = "library_update_manga_restriction"
        static let libraryUpdateDeviceRestrictions = "library_update_restriction"
        static let libraryUpdateRefreshDetails = "refresh_covers_too"
        static let downloadNewChapters = "download_new"
        static let removeAfterReadSlots = "remove_after_read_slots"
        static let removeAfterMarkedAsRead = "pref_remove_after_marked_as_read_key"
        static let lastLibraryUpdate = "library_update_last_timestamp"

        static let startingTab = "starting_tab"
        static let dateFormat = "app_date_format"
        static let useBiometrics = "use_biometrics"
        static let lockAfter = "lock_after"
        static let secureScreen = "secure_screen_v2"
    }
}

/// J2K's library layouts (`LibraryItem.LAYOUT_*`).
/// How the library shows its categories: all in one list, or one at a time under pills or a title.
enum LibraryCategoryLayout: String, CaseIterable, Identifiable {
    case sections
    case tabs
    case titleOnly

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .sections: "Sections"
        case .tabs: "Tabs"
        case .titleOnly: "Title only"
        }
    }
}

/// Settings › Library › Category header: whether the category header stays under the top bar while scrolling.
enum LibraryCategoryHeaderBehaviour: String, CaseIterable, Identifiable {
    /// Pins under the top bar; once pinned it is one Liquid Glass bar with the toolbar.
    case stick
    /// An ordinary row that scrolls away with the covers.
    case scrollAway

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .stick: "Stick"
        case .scrollAway: "Scroll away"
        }
    }

    /// Reads a stored value, including the earlier "glass" (stick) and "hideOnScroll" (scroll away).
    init?(stored: String?) {
        switch stored {
        case "stick", "glass": self = .stick
        case "scrollAway", "hideOnScroll": self = .scrollAway
        default: return nil
        }
    }
}

enum LibraryLayout: Int, CaseIterable, Identifiable {
    case list = 0
    case compactGrid = 1
    case comfortableGrid = 2
    case coverOnlyGrid = 3

    var id: Int {
        rawValue
    }

    var title: String {
        switch self {
        case .list: "List"
        case .compactGrid: "Compact grid"
        case .comfortableGrid: "Comfortable grid"
        case .coverOnlyGrid: "Cover only grid"
        }
    }
}

/// J2K's unread badge setting.
enum UnreadBadge: Int, CaseIterable, Identifiable {
    case hidden = 0
    case dot = 1
    case count = 2

    var id: Int {
        rawValue
    }

    var title: String {
        switch self {
        case .hidden: "Hide"
        case .dot: "Unread dot"
        case .count: "Unread count"
        }
    }
}

/// J2K's `LibrarySort`, with its main values.
enum LibrarySort: Int, CaseIterable, Identifiable {
    case title = 0
    case lastRead = 1
    case latestChapter = 2
    case unread = 3
    case totalChapters = 4
    case dateAdded = 5
    case dateFetched = 6
    case dragAndDrop = 7
    case personalScore = 8

    var id: Int {
        rawValue
    }

    var title: String {
        switch self {
        case .title: "Title"
        case .lastRead: "Last read"
        case .latestChapter: "Latest chapter"
        case .unread: "Unread"
        case .totalChapters: "Total chapters"
        case .dateAdded: "Date added"
        case .dateFetched: "Date fetched"
        case .dragAndDrop: "Drag & drop"
        case .personalScore: "Your score"
        }
    }

    var systemImage: String {
        switch self {
        case .title: "textformat.abc"
        case .lastRead: "book"
        case .latestChapter: "sparkles"
        case .unread: "eye.slash"
        case .totalChapters: "number"
        case .dateAdded: "heart"
        case .dateFetched: "calendar"
        case .dragAndDrop: "arrow.up.arrow.down"
        case .personalScore: "star"
        }
    }

    /// J2K reverses these so "descending" means newest first by default.
    var hasInvertedSort: Bool {
        [.lastRead, .dateAdded, .latestChapter, .dateFetched, .personalScore].contains(self)
    }
}

/// J2K's `SecureScreenMode`: when the app hides its contents in the app switcher.
enum SecureScreenMode: String, CaseIterable, Identifiable {
    case always = "ALWAYS"
    case incognito = "INCOGNITO"
    case never = "NEVER"

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .always: "Always"
        case .incognito: "In incognito mode"
        case .never: "Never"
        }
    }
}
