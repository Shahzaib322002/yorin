import SwiftUI

// MARK: Browse search history and migration sources

/// Kept out of `AppPreferences.swift`'s stored properties; the getters and setters report to
/// the observation registrar themselves, so views still update.
extension AppPreferences {
    private enum BrowseKeys {
        static let searchHistory = "browse_search_history"
        static let migrationSources = "migrate_sources"
    }

    /// Recent browse and global searches, newest first (see `SearchHistory`).
    var searchHistory: [String] {
        get {
            access(keyPath: \.searchHistory)
            return defaults.stringArray(forKey: BrowseKeys.searchHistory) ?? []
        }
        set {
            withMutation(keyPath: \.searchHistory) { defaults.set(newValue, forKey: BrowseKeys.searchHistory) }
        }
    }

    /// Source IDs migration searches, in order; empty means every visible source. J2K's
    /// `migrationSources`, stored the same way ("id/id/id").
    var migrationSources: String {
        get {
            access(keyPath: \.migrationSources)
            return defaults.string(forKey: BrowseKeys.migrationSources) ?? ""
        }
        set {
            withMutation(keyPath: \.migrationSources) { defaults.set(newValue, forKey: BrowseKeys.migrationSources) }
        }
    }

    func recordSearch(_ query: String) {
        searchHistory = SearchHistory.adding(query, to: searchHistory)
    }
}

extension View {
    /// Recent searches under the search field while it is active: tap one to search it again,
    /// swipe or long-press to remove it, or clear them all.
    func searchHistorySuggestions(text: String, preferences: AppPreferences) -> some View {
        searchSuggestions {
            let suggestions = SearchHistory.suggestions(for: text, in: preferences.searchHistory)
            if !suggestions.isEmpty {
                Section("Recent searches") {
                    ForEach(suggestions, id: \.self) { query in
                        Label(query, systemImage: "clock.arrow.circlepath")
                            .searchCompletion(query)
                            .swipeActions {
                                Button("Remove", systemImage: "trash", role: .destructive) {
                                    preferences.searchHistory = SearchHistory.removing(
                                        query,
                                        from: preferences.searchHistory
                                    )
                                }
                            }
                            .contextMenu {
                                Button("Remove from history", systemImage: "trash", role: .destructive) {
                                    preferences.searchHistory = SearchHistory.removing(
                                        query,
                                        from: preferences.searchHistory
                                    )
                                }
                            }
                    }
                    if text.trimmingCharacters(in: .whitespaces).isEmpty {
                        Button("Clear search history", role: .destructive) {
                            preferences.searchHistory = []
                        }
                    }
                }
            }
        }
    }
}
