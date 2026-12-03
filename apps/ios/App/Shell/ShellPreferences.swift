import SwiftUI

/// Shell settings, kept out of `AppPreferences.swift`'s stored properties; the accessors report
/// to the observation registrar themselves, so views still update.
extension AppPreferences {
    private enum ShellKeys {
        static let showSearchTab = "show_search_tab"
    }

    /// Whether the tab bar has a Search tab for global search. On by default.
    var showSearchTab: Bool {
        get {
            access(keyPath: \.showSearchTab)
            return defaults.object(forKey: ShellKeys.showSearchTab) as? Bool ?? true
        }
        set {
            withMutation(keyPath: \.showSearchTab) { defaults.set(newValue, forKey: ShellKeys.showSearchTab) }
        }
    }

    /// The tabs shown in the tab bar, in order.
    var visibleTabs: [RootView.Tab] {
        RootView.Tab.allCases.filter { $0 != .search || showSearchTab }
    }

    /// The tab the app opens on; a hidden starting tab falls back to the library.
    var startingRootTab: RootView.Tab {
        let tabs = RootView.Tab.allCases
        let tab = tabs.indices.contains(startingTab) ? tabs[startingTab] : .library
        return visibleTabs.contains(tab) ? tab : .library
    }
}

extension Bundle {
    var shortVersion: String {
        object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }
}
