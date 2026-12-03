import MediaCore
import SwiftUI

/// Search › Movies & TV: once typing pauses (600 ms) every enabled catalog with a search extra is asked. A Top match
/// card (the first catalog's first result), then one carousel per catalog headed "Movies · Cinemeta".
struct TVSearchResults: View {
    let query: String

    @Environment(AppModel.self) private var app
    @State private var rows: [Row] = []
    @State private var searched = ""

    struct Row: Identifiable {
        let id: String
        let title: String
        var items: [StremioMetaPreview]?
        var failed = false
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 22) {
            if searched.isEmpty {
                ContentUnavailableView(
                    "Search movies and shows",
                    systemImage: "film.stack",
                    description: Text("Your add-ons' catalogs are searched as you type.")
                )
                .padding(.top, 60)
            } else {
                if let top = rows.lazy.compactMap({ $0.items?.first }).first {
                    TVTopMatch(item: top)
                }
                ForEach(rows) { row in
                    if let items = row.items, !items.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            DiscoverHeader(title: row.title)
                            TVPosterRow(items: items)
                        }
                    } else if row.items == nil, !row.failed {
                        VStack(alignment: .leading, spacing: 10) {
                            DiscoverHeader(title: row.title)
                            PosterRowSkeleton()
                        }
                    }
                }
                if !rows.isEmpty, rows.allSatisfy({ $0.failed || $0.items?.isEmpty == true }) {
                    ContentUnavailableView.search(text: searched)
                }
                if rows.isEmpty {
                    ContentUnavailableView(
                        "No add-on can search",
                        systemImage: "magnifyingglass",
                        description: Text("Add a catalog add-on with search in Extensions & Add-ons.")
                    )
                }
            }
        }
        .padding(.vertical, 12)
        .task(id: query) {
            let text = query.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else {
                searched = ""
                rows = []
                return
            }
            try? await Task.sleep(for: MediaSearchView.debounce)
            guard !Task.isCancelled else { return }
            await search(text)
        }
    }

    private func search(_ text: String) async {
        let hub = app.media.stremio
        await hub.start()
        let catalogs = StremioSelection.searchCatalogs(hub.refs)
        searched = text
        rows = catalogs.map { pair in
            Row(
                id: "\(pair.addon.manifest.id)/\(pair.catalog.key)",
                title: "\(TVDiscoverModel.typeName(pair.catalog.type)) · \(pair.addon.name)"
            )
        }
        await withTaskGroup(of: (Int, [StremioMetaPreview]?).self) { group in
            for (index, pair) in catalogs.enumerated() {
                group.addTask {
                    let items = try? await hub.catalog(
                        pair.addon,
                        pair.catalog,
                        extras: [(name: "search", value: text)]
                    )
                    return (index, items)
                }
            }
            for await (index, items) in group {
                guard searched == text, rows.indices.contains(index) else { continue }
                rows[index].items = items ?? []
                rows[index].failed = items == nil
            }
        }
    }
}

/// The top match: poster, title, "Movie · 2010 · ★ 8.8", two lines of description, up to three genre capsules.
private struct TVTopMatch: View {
    let item: StremioMetaPreview

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            MediaSectionHeader(title: "Top match", systemImage: "star.fill")
            NavigationLink(value: Route.mediaDetail(TVDiscoverModel.target(item))) {
                HStack(alignment: .top, spacing: 14) {
                    MediaPosterCell(title: "", coverURL: item.poster).frame(width: 96)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.name).font(.headline).lineLimit(2)
                        Text(facts).font(.subheadline).foregroundStyle(.secondary)
                        if let description = item.description {
                            Text(description).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                        }
                        HStack(spacing: 6) {
                            ForEach(item.genres.prefix(3), id: \.self) { genre in
                                Text(genre)
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(.primary.opacity(0.07), in: Capsule())
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var facts: String {
        [
            item.type == "movie" ? "Movie" : "Show",
            item.year.map(String.init),
            item.imdbRating.flatMap { $0 > 0 ? String(format: "★ %.1f", $0) : nil },
        ].compactMap(\.self).joined(separator: " · ")
    }
}
