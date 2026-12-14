import Foundation
import MangaData

/// The settings folder sync carries between devices: reading, library display and sort, theme,
/// browse and update preferences. Left out on purpose, as they belong to one device: download
/// and backup folders, brightness and colour filters, grid size and page layout (screen size),
/// app icon, security, onboarding and "seen once" flags, and anything holding local row IDs
/// (collapsed categories, the categories new chapters download for). Library update categories
/// sync because they are stored by name.
///
/// Keys are the UserDefaults keys (J2K's), each with the type stored under it.
enum SyncedSettings {
    enum Kind {
        case bool, int, double, string, strings
    }

    typealias Keys = AppPreferences.Keys

    static let kinds: [String: Kind] = {
        var kinds: [String: Kind] = [:]
        for key in [
            Keys.amoledDark, Keys.browseAsList, Keys.onlySearchPinned, Keys.uniformGrid, Keys.downloadBadge,
            Keys.showAllCategories, Keys.categoryItemCounts, Keys.librarySortAscending, Keys.hideStartReadingButton,
            Keys.showPageNumber, Keys.keepScreenOn, Keys.readerShowWebButton, Keys.readerShowTapZonesOnOpen,
            Keys.libraryUpdateRefreshDetails, Keys.downloadNewChapters, Keys.removeAfterMarkedAsRead,
            ReaderCapture.longTapKey, DownloadOptions.Keys.downloadAheadOnlyOnWiFi,
            DownloadOptions.Keys.newChaptersOnlyOnWiFi, DownloadOptions.Keys.cleanupKeepsBookmarked,
            // The reader's own settings (`ReaderSettings`).
            "crop_borders", "crop_borders_webtoon", "navigate_pan", "reader_double_tap_zoom",
            "invert_double_pages", "shift_double_pages", ReaderSettings.Keys.sidePanel,
            ReaderSettings.Keys.enhancePages,
            // Recents display options.
            RecentsOptionKeys.collapseHistory, RecentsOptionKeys.collapseUpdates, RecentsOptionKeys.showReadInAll,
            RecentsOptionKeys.sortFetchedTime, RecentsOptionKeys.showTitleFirst, RecentsOptionKeys.showUpdatedTime,
            RecentsOptionKeys.showRemoveHistory, RecentsOptionKeys.showReadingStats, RecentsOptionKeys.showToday,
            // Library extras: stalled series and tracker status badges.
            LibraryInsightsSettings.Keys.stalledEnabled, LibraryInsightsSettings.Keys.stalledFilter,
            LibraryInsightsSettings.Keys.statusBadges,
            // Reading habits.
            HabitSettings.Keys.goalEnabled, HabitSettings.Keys.readerToast, HabitSettings.Keys.pickUpAgain,
            HabitSettings.Keys.readingLock, TitlePageSettings.sameKey,
        ] {
            kinds[key] = .bool
        }
        for key in [
            Keys.nightMode, Keys.libraryLayout, Keys.unreadBadge, Keys.librarySort, Keys.filterUnread,
            Keys.filterDownloaded, Keys.filterCompleted, Keys.filterTracked, Keys.filterBookmarked,
            Keys.filterMangaType, Keys.defaultReadingMode, Keys.readerBackground, Keys.readerPreloadSize,
            Keys.pagerNavigation, Keys.webtoonNavigation, Keys.webtoonSidePadding, Keys.libraryUpdateInterval,
            Keys.removeAfterReadSlots, Keys.startingTab, DownloadOptions.Keys.downloadAhead,
            DownloadOptions.Keys.deleteAfterDays,
            "pref_image_scale_type_key", "pref_zoom_start_key", "pref_double_tap_anim_speed", "recents_view_type",
            LibraryInsightsSettings.Keys.stalledDays, HabitSettings.Keys.dailyGoal,
            ReaderSettings.Keys.webtoonPageGap, ReaderSettings.Keys.webtoonWideSidePadding,
        ] {
            kinds[key] = .int
        }
        for key in [
            Keys.lightTheme, Keys.darkTheme, Keys.invertTapping, Keys.sliderPlacement, Keys.dateFormat,
            "default_manga_order", "filter_order", RecentsOptionKeys.historyGrouping, RecentsOptionKeys.updatesGrouping,
            RecentsOptionKeys.showDownloads,
            // Smart categories, as JSON; rules name categories rather than numbering them.
            SmartCategoryStore.key,
            // Ratings, notes, page bookmarks, the binge queue and top lists, as JSON keyed by
            // source and URL.
            PersonalStore.Keys.ratings, PersonalStore.Keys.queue, PersonalStore.Keys.lists,
            PersonalStore.Keys.bookmarks,
            // Reading plan: chapters a day per queued series (JSON), and how the goal is counted.
            PersonalStore.Keys.dailyCounts, HabitSettings.Keys.goalMode,
            // Title page layouts, as JSON per kind of page and one shared by all.
        ] + TitlePageSettings.layoutKeys {
            kinds[key] = .string
        }
        for key in [
            Keys.pinnedSources, Keys.hiddenSources, Keys.enabledLanguages, Keys.extensionRepositories,
            Keys.libraryUpdateRestrictions, Keys.libraryUpdateDeviceRestrictions,
            // Library update categories, stored by name so they mean the same on every device.
            LibraryUpdateSettings.Keys.includedCategories, LibraryUpdateSettings.Keys.excludedCategories,
            // Local dates the reading goal was met; merged as a union.
            HabitSettings.Keys.metDays,
        ] {
            kinds[key] = .strings
        }
        return kinds
    }()

    /// The synced settings this device has stored; ones never set are left out.
    static func values(in defaults: UserDefaults) -> [String: SyncSettingValue] {
        var values: [String: SyncSettingValue] = [:]
        for (key, kind) in kinds {
            guard let stored = defaults.object(forKey: key) else { continue }
            values[key] = value(stored, as: kind)
        }
        return values
    }

    static func value(_ stored: Any, as kind: Kind) -> SyncSettingValue? {
        switch kind {
        case .bool: (stored as? Bool).map(SyncSettingValue.bool)
        case .int: (stored as? Int).map(SyncSettingValue.int)
        case .double: (stored as? Double).map(SyncSettingValue.double)
        case .string: (stored as? String).map(SyncSettingValue.string)
        case .strings: (stored as? [String]).map(SyncSettingValue.strings)
        }
    }

    /// Whether this build syncs `key` and `value` has the type it is stored with.
    static func accepts(_ key: String, _ value: SyncSettingValue) -> Bool {
        switch (kinds[key], value) {
        case (.bool, .bool), (.int, .int), (.double, .double), (.string, .string), (.strings, .strings): true
        default: false
        }
    }

    static func write(_ values: [String: SyncSettingValue], to defaults: UserDefaults) {
        for (key, value) in values {
            // Days the goal was met only grow: a device keeps its own and adds the others'.
            if key == HabitSettings.Keys.metDays, case let .strings(days) = value {
                let own = defaults.stringArray(forKey: key) ?? []
                defaults.set(Array(Set(own).union(days)).sorted(), forKey: key)
                continue
            }
            switch value {
            case let .bool(value): defaults.set(value, forKey: key)
            case let .int(value): defaults.set(value, forKey: key)
            case let .double(value): defaults.set(value, forKey: key)
            case let .string(value): defaults.set(value, forKey: key)
            case let .strings(value): defaults.set(value, forKey: key)
            }
        }
    }
}

extension AppPreferences {
    /// Picks up synced values written to the defaults underneath. `@AppStorage` views follow the
    /// defaults on their own; these objects keep copies.
    func reloadSyncedSettings() {
        let fresh = AppPreferences(defaults: defaults)
        func take(_ keyPath: ReferenceWritableKeyPath<AppPreferences, some Equatable>) {
            if self[keyPath: keyPath] != fresh[keyPath: keyPath] {
                self[keyPath: keyPath] = fresh[keyPath: keyPath]
            }
        }
        take(\.nightMode)
        take(\.lightTheme)
        take(\.darkTheme)
        take(\.amoledDark)
        take(\.pinnedSources)
        take(\.hiddenSources)
        take(\.enabledLanguages)
        take(\.browseAsList)
        take(\.onlySearchPinned)
        take(\.extensionRepositories)
        take(\.libraryLayout)
        take(\.uniformGrid)
        take(\.unreadBadge)
        take(\.downloadBadge)
        take(\.showAllCategories)
        take(\.categoryItemCounts)
        take(\.librarySort)
        take(\.librarySortAscending)
        take(\.filterUnread)
        take(\.filterDownloaded)
        take(\.filterCompleted)
        take(\.filterTracked)
        take(\.filterBookmarked)
        take(\.filterMangaType)
        take(\.hideStartReadingButton)
        reloadReaderAndUpdateSettings(from: fresh)
    }

    private func reloadReaderAndUpdateSettings(from fresh: AppPreferences) {
        func take(_ keyPath: ReferenceWritableKeyPath<AppPreferences, some Equatable>) {
            if self[keyPath: keyPath] != fresh[keyPath: keyPath] {
                self[keyPath: keyPath] = fresh[keyPath: keyPath]
            }
        }
        take(\.defaultReadingMode)
        take(\.readerBackground)
        take(\.showPageNumber)
        take(\.keepScreenOn)
        take(\.readerPreloadSize)
        take(\.pagerNavigation)
        take(\.webtoonNavigation)
        take(\.invertTapping)
        take(\.webtoonSidePadding)
        take(\.readerSliderPlacement)
        take(\.readerShowWebButton)
        take(\.readerShowTapZonesOnOpen)
        take(\.libraryUpdateInterval)
        take(\.libraryUpdateRestrictions)
        take(\.libraryUpdateDeviceRestrictions)
        take(\.libraryUpdateRefreshDetails)
        take(\.downloadNewChapters)
        take(\.removeAfterReadSlots)
        take(\.removeAfterMarkedAsRead)
        take(\.startingTab)
        take(\.dateFormat)
    }
}

extension ReaderSettings {
    /// As `AppPreferences.reloadSyncedSettings`, for the reader settings that sync.
    func reloadSyncedSettings() {
        let fresh = ReaderSettings(defaults: defaults)
        func take(_ keyPath: ReferenceWritableKeyPath<ReaderSettings, some Equatable>) {
            if self[keyPath: keyPath] != fresh[keyPath: keyPath] {
                self[keyPath: keyPath] = fresh[keyPath: keyPath]
            }
        }
        take(\.scaleType)
        take(\.zoomStart)
        take(\.cropBorders)
        take(\.cropBordersWebtoon)
        take(\.navigateToPan)
        take(\.doubleTapZoom)
        take(\.doubleTapSpeed)
        take(\.invertDoublePages)
        take(\.shiftDoublePages)
        take(\.webtoonPageGap)
        take(\.webtoonWideSidePadding)
        take(\.sidePanel)
        take(\.enhancePages)
    }
}
