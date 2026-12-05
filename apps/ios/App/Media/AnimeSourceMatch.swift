import Foundation
import MangaData
import MediaCore
import MediaRuntime
import SwiftUI

/// Where to watch an anime on another source (`docs/anime-match.md`): AniList identifies the title and the source's
/// entry is picked automatically (`AnimeMatch`); only when AniList fails or doesn't know the title does the user pick
/// from the source's own search, labelled as such.
@MainActor
enum AnimeSourceMatch {
    /// What AniList said, and the entry when it knew the title.
    struct Basis {
        var basis: AnimeMatchBasis
        var catalog: CatalogMedia?
    }

    /// AniList's entries this launch, by id; a failed lookup is not remembered.
    private static var entries: [Int: CatalogMedia] = [:]
    private static let lookupTimeout: Duration = .seconds(10)

    /// The entry for `anilistID`, else AniList's confident search result for `title`.
    static func basis(anilistID: Int64?, title: String) async -> Basis {
        let lookup: Result<CatalogMedia?, Error>
        do {
            lookup = try await .success(withTimeout { try await entry(anilistID: anilistID, title: title) })
        } catch {
            lookup = .failure(error)
        }
        let basis = AnimeMatchBasis.from(lookup.map { $0.map(CatalogMatchScoring.identity) })
        if case let .success(catalog?) = lookup {
            entries[catalog.id] = catalog
            return Basis(basis: basis, catalog: catalog)
        }
        return Basis(basis: basis, catalog: nil)
    }

    private static func entry(anilistID: Int64?, title: String) async throws -> CatalogMedia? {
        if let anilistID {
            if let cached = entries[Int(anilistID)] {
                return cached
            }
            return try await AniListCatalogClient.shared.media(id: Int(anilistID))
        }
        let text = TitleSimilarity.searchableMainTitle(title)
        guard !text.isEmpty else { return nil }
        let found = try await AniListCatalogClient.shared.search(text, adult: false)
        guard let best = AniListMatchSheet.ranked(found, titles: [title]).first,
              best.score >= AnimeMatch.accept else { return nil }
        return best.media
    }

    private static func withTimeout<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: lookupTimeout)
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw URLError(.timedOut) }
            return first
        }
    }

    /// The source's entry for the title: the one remembered for it (picked by hand or matched before), else a fresh
    /// automatic match, which is remembered. Nil when the source has no confident match.
    static func match(app: AppModel, catalog: CatalogMedia, sourceID: Int64) async -> CatalogMatch? {
        let saved = await (try? app.database.mediaMappings(
            catalogProvider: CatalogMatcher.provider,
            catalogID: String(catalog.id)
        )) ?? []
        if let row = saved.first(where: { $0.sourceID == sourceID }) {
            return CatalogMatch(
                sourceID: sourceID,
                sourceName: app.media.sourceName(id: sourceID),
                url: row.url,
                title: catalog.title,
                cover: catalog.cover,
                verified: false,
                score: nil
            )
        }
        guard let found = await CatalogMatcher(app: app).matchOn(catalog, sourceID: sourceID) else { return nil }
        let mapping = MediaMappingRecord(
            catalogProvider: CatalogMatcher.provider,
            catalogID: String(catalog.id),
            sourceID: sourceID,
            url: found.url,
            manual: false,
            updatedAt: .now
        )
        try? await app.database.saveMediaMapping(mapping)
        return found
    }

    /// "Not right? Choose another": the user's pick wins over every automatic match from now on.
    static func choose(app: AppModel, catalog: CatalogMedia, sourceID: Int64, url: String) async {
        await CatalogMatcher(app: app).choose(catalog, sourceID: sourceID, url: url)
    }

    /// The source's own search results for `query`, best score first when AniList knew the title.
    static func search(host: MediaSourceHost, query: String, catalog: CatalogMedia?) async throws -> [MediaItem] {
        let found = try await host.search(query: query, page: 1)
        guard let catalog else { return found }
        let identity = CatalogMatchScoring.identity(catalog)
        return AnimeMatch.rank(identity, found.map(CatalogMatchScoring.candidate))
            .compactMap { ranked in found.first { $0.url == ranked.candidate.url } }
    }
}

/// One of a source's search results: cover, title and its facts.
struct AnimeEntryRow: View {
    let item: MediaItem

    var body: some View {
        HStack(spacing: 12) {
            MediaPoster(title: item.title, coverURL: item.cover, cornerRadius: 6)
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).lineLimit(2)
                if let caption = MediaItemCaption.text(item) {
                    Text(caption).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

/// "Not right? Choose another": the source's own search for the title (best AniList score first), editable.
struct AnimeEntryPicker: View {
    let sourceID: Int64
    let title: String
    let catalog: CatalogMedia?
    let onPick: (MediaItem) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [MediaItem]?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                ForEach(results ?? []) { item in
                    Button {
                        dismiss()
                        onPick(item)
                    } label: {
                        AnimeEntryRow(item: item)
                    }
                    .buttonStyle(.plain)
                }
                if results?.isEmpty == true {
                    ContentUnavailableView.search(text: query)
                } else if let error {
                    ContentUnavailableView(
                        "Couldn't search",
                        systemImage: "exclamationmark.triangle",
                        description: Text(error)
                    )
                }
            }
            .overlay {
                if results == nil, error == nil {
                    ProgressView()
                }
            }
            .themedBackground()
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .onSubmit(of: .search) { Task { await search() } }
            .task {
                query = catalog?.romaji ?? title
                await search()
            }
            .navigationTitle(app.media.sourceName(id: sourceID))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .formSheetSizing()
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        results = nil
        error = nil
        guard let host = await app.media.host(for: sourceID) else {
            error = "This source isn't installed."
            return
        }
        do {
            results = try await AnimeSourceMatch.search(host: host, query: text, catalog: catalog)
        } catch {
            self.error = error.localizedDescription
        }
    }
}
