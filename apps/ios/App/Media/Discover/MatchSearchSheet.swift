import MediaRuntime
import SwiftUI

/// "Change" / "Find on sources": a search field prefilled with the romaji title and the results grouped by source,
/// best score first. Picking one replaces the saved match and opens it.
struct MatchSearchSheet: View {
    let media: CatalogMedia
    let picked: (CatalogMatch) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var query: String
    @State private var results: [(source: MediaHub.SourceSummary, items: [MediaItem])] = []
    @State private var searching = false
    @State private var searched = false

    init(media: CatalogMedia, picked: @escaping (CatalogMatch) -> Void) {
        self.media = media
        self.picked = picked
        _query = State(initialValue: media.romaji ?? media.title)
    }

    var body: some View {
        NavigationStack {
            List {
                if searching, results.isEmpty {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                } else if searched, results.isEmpty {
                    ContentUnavailableView(
                        app.media.sources(for: .anime).isEmpty ? "No anime sources yet" : "No results",
                        systemImage: "magnifyingglass",
                        description: Text(app.media.sources(for: .anime).isEmpty
                            ? "Install a source from Browse → Sources."
                            : "Try another title.")
                    )
                    .listRowBackground(Color.clear)
                }
                ForEach(results, id: \.source.id) { group in
                    Section(group.source.name) {
                        ForEach(group.items.prefix(8)) { item in
                            Button {
                                choose(item, source: group.source)
                            } label: {
                                AnimeEntryRow(item: item)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .themedRows()
                }
            }
            .listStyle(.insetGrouped)
            .themedBackground()
            .navigationTitle("Find on sources")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .onSubmit(of: .search) { Task { await search() } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task { await search() }
        }
        .formSheetSizing()
        .accessibilityIdentifier("catalog.matchSheet")
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        searching = true
        results = []
        results = await CatalogMatcher(app: app).searchAll(media, query: text)
        searching = false
        searched = true
    }

    private func choose(_ item: MediaItem, source: MediaHub.SourceSummary) {
        let match = CatalogMatch(
            sourceID: source.id,
            sourceName: source.name,
            url: item.url,
            title: item.title,
            cover: item.cover ?? media.cover,
            verified: false
        )
        Task {
            await CatalogMatcher(app: app).choose(media, sourceID: source.id, url: item.url)
            Haptics.play(.success)
            dismiss()
            picked(match)
        }
    }
}
