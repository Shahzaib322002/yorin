import SwiftUI

/// The Search tab: one field that searches every enabled source at once (J2K's global search).
/// Before a search it shows recent searches and which sources take part; submitting opens the
/// results page.
struct SearchTabView: View {
    /// The scope capsules and shared query while media is on; nil keeps the plain manga search.
    var scopes: SearchScopeState?

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.navigate) private var navigate
    @Environment(\.palette) private var palette
    @State private var query = ""

    var body: some View {
        List {
            if let scopes {
                Section {
                    SearchScopeChips(state: scopes)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            if app.sources.isEmpty {
                Section {
                    ContentUnavailableView(
                        "No sources yet",
                        systemImage: "puzzlepiece.extension",
                        description: Text("Install extensions from Browse to search across them.")
                    )
                    .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    scopeRow
                } footer: {
                    Text("Change which sources are searched in Settings → Browse.")
                }
                .themedRows()
                if !preferences.searchHistory.isEmpty {
                    recentSearches
                }
            }
        }
        .listStyle(.insetGrouped)
        .themedBackground()
        .navigationTitle("Search")
        .searchable(
            text: queryBinding,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: scopes == nil ? "Search all sources" : "Search manga"
        )
        .searchHistorySuggestions(text: queryBinding.wrappedValue, preferences: preferences)
        .onSubmit(of: .search) { search(queryBinding.wrappedValue) }
    }

    /// The scopes' shared query while they're shown, so switching scope keeps it.
    private var queryBinding: Binding<String> {
        if let scopes {
            return Binding { scopes.query } set: { scopes.query = $0 }
        }
        return $query
    }

    private var scopeRow: some View {
        let count = searchedSourceCount
        return HStack(spacing: 14) {
            SettingsIcon(systemImage: "globe", color: palette.primary)
            VStack(alignment: .leading, spacing: 2) {
                Text(preferences.onlySearchPinned ? "Pinned sources" : "All enabled sources")
                Text("\(count) source\(count == 1 ? "" : "s") searched")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var recentSearches: some View {
        Section {
            ForEach(preferences.searchHistory.prefix(12), id: \.self) { recent in
                Button { search(recent) } label: {
                    HStack {
                        Label(recent, systemImage: "clock.arrow.circlepath")
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "arrow.up.left").font(.footnote).foregroundStyle(.tertiary)
                    }
                }
                .swipeActions {
                    Button("Remove", systemImage: "trash", role: .destructive) {
                        preferences.searchHistory = SearchHistory.removing(recent, from: preferences.searchHistory)
                    }
                }
            }
        } header: {
            HStack {
                Text("Recent searches")
                Spacer()
                Button("Clear") { preferences.searchHistory = [] }
                    .font(.footnote)
                    .textCase(nil)
            }
        }
        .themedRows()
    }

    private var searchedSourceCount: Int {
        GlobalSearchModel.searchableSources(
            app.sources.map(SourceItem.init),
            pinned: preferences.pinnedSources,
            hidden: preferences.hiddenSources,
            languages: preferences.enabledLanguages,
            onlyPinned: preferences.onlySearchPinned
        ).count
    }

    private func search(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        preferences.recordSearch(trimmed)
        navigate(.globalSearch(query: trimmed))
    }
}
