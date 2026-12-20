import Foundation
import SwiftUI
import Testing
@testable import Tachiyomi

@MainActor
struct RootViewTests {
    @Test func tabsKeepJ2KsFirstThreeThenSearchAndSettings() {
        #expect(RootView.Tab.allCases.map(\.title) == ["Library", "Recents", "Browse", "Search", "Settings"])
        // The starting screen preference keeps J2K's indices.
        #expect(RootView.Tab.allCases.prefix(3).map(\.rawValue) == [0, 1, 2])
    }

    @Test func searchTabCanBeTurnedOff() throws {
        let suite = "tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        #expect(preferences.showSearchTab)
        #expect(preferences.visibleTabs.contains(.search))
        preferences.startingTab = RootView.Tab.search.rawValue
        #expect(preferences.startingRootTab == .search)
        preferences.showSearchTab = false
        #expect(!preferences.visibleTabs.contains(.search))
        #expect(preferences.visibleTabs.last == .settings)
        #expect(preferences.startingRootTab == .library)
        #expect(!AppPreferences(defaults: defaults).showSearchTab)
    }

    @Test func aidokuThemeUsesSystemPinkOnGroupedBackgrounds() {
        #expect(AppTheme(rawValue: "AIDOKU") == .aidoku)
        #expect(AppTheme.aidoku.palette(dark: false).primary == Color(hex: 0xFF2D55))
        #expect(AppTheme.aidoku.palette(dark: false).background == Color(hex: 0xF2F2F7))
        #expect(AppTheme.aidoku.palette(dark: true).background == Color(hex: 0x000000))
    }

    @Test func settingsSectionsMatchJ2KInOrder() {
        #expect(SettingsView.Section.allCases.map(\.title) == [
            "General", "Appearance", "Library", "Reader", "Reading habits", "Downloads", "Browse", "Tracking", "Discord",
            // Not in J2K: folder sync, Spotlight and Handoff.
            "Sync", "Backup and restore", "Security", "Advanced", "About",
        ])
    }
}

@MainActor
struct AppPreferencesTests {
    func makeDefaults() -> UserDefaults {
        let suite = "tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test func defaultsMatchJ2K() {
        let preferences = AppPreferences(defaults: makeDefaults())
        #expect(preferences.nightMode == .system)
        #expect(preferences.lightTheme == .tachiyomi)
        #expect(preferences.darkTheme == .tachiyomi)
        #expect(!preferences.amoledDark)
        #expect(!preferences.incognitoMode)
    }

    @Test func storesUnderJ2KKeysAndRawValues() {
        let defaults = makeDefaults()
        let preferences = AppPreferences(defaults: defaults)
        preferences.nightMode = .dark
        preferences.darkTheme = .tokyoNight
        preferences.amoledDark = true
        #expect(defaults.integer(forKey: "night_mode") == 2)
        #expect(defaults.string(forKey: "dark_theme") == "TOKYO_NIGHT")
        #expect(defaults.bool(forKey: "pref_theme_dark_amoled_key"))

        let reloaded = AppPreferences(defaults: defaults)
        #expect(reloaded.nightMode == .dark)
        #expect(reloaded.darkTheme == .tokyoNight)
    }

    @Test func amoledOnlyBlackensDarkBackgrounds() {
        #expect(AppTheme.tachiyomi.palette(dark: true, amoled: true).background == .black)
        #expect(AppTheme.tachiyomi.palette(dark: false, amoled: true).background != .black)
    }

    @Test func yotsubaHasNoDarkVariant() {
        #expect(!AppTheme.yotsuba.hasDarkVariant)
        #expect(AppTheme.yotsuba.palette(dark: true) == AppTheme.yotsuba.palette(dark: false))
    }

    @Test func blueTakoHasBothVariantsWithBlueAccents() {
        #expect(AppTheme.blueTako.hasDarkVariant)
        #expect(AppTheme.blueTako.palette(dark: true) != AppTheme.blueTako.palette(dark: false))
        #expect(AppTheme.blueTako.palette(dark: false).primary == Color(hex: 0x2F5FA8))
        #expect(AppTheme(rawValue: "BLUE_TAKO") == .blueTako)
    }

    @Test func appIconOptionsMapToAlternateIconNames() {
        // Crescent O (Yorin) is the primary icon of both builds; the old ones stay as alternates,
        // under the set names they always had, so an icon picked before the rename stays picked.
        #expect(AppIconOption.primary == .yorin)
        #expect(AppIconOption.yorin.alternateName == nil)
        #expect(AppIconOption.available.compactMap(\.alternateName) == [
            "ShioriIcon",
            "AppIcon",
            "AppIconLight",
            "AppIconBlue",
            "AppIconClassic",
        ])
        #expect(AppIconOption(alternateName: nil) == .yorin)
        #expect(AppIconOption(alternateName: "AppIcon") == .dark)
        #expect(AppIconOption(alternateName: "AppIconBlue") == .blue)
        #expect(AppIconOption(alternateName: "Unknown") == .yorin)
        for option in AppIconOption.available {
            #expect(UIImage(named: option.previewImage) != nil)
        }
        // Tests run in the YorinFriends build; build-keyed code reads its old name.
        #expect(!Brand.isShiori)
        #expect(Brand.legacyName == "Shiori Friends")
        #expect(Brand.name == "Yorin Friends")
    }
}
