import MangaData
import MediaRuntime
import Observation
import SwiftUI

/// A paged list of `MediaItem`s: search results or one home row. Stops when a page comes back empty or repeats.
@MainActor
@Observable
final class MediaPager {
    typealias Fetch = @Sendable (Int) async throws -> [MediaItem]

    private(set) var items: [MediaItem] = []
    private(set) var loading = false
    private(set) var exhausted = false
    var error: String?
    var challenge: WebPage?
    @ObservationIgnored private var page = 0
    @ObservationIgnored private var fetch: Fetch?

    func reset(_ fetch: @escaping Fetch) async {
        self.fetch = fetch
        items = []
        page = 0
        exhausted = false
        error = nil
        await loadMore()
    }

    func loadMore() async {
        guard let fetch, !loading, !exhausted else { return }
        loading = true
        defer { loading = false }
        do {
            let next = try await fetch(page + 1)
            let known = Set(items.map(\.url))
            let fresh = next.filter { !known.contains($0.url) }
            if fresh.isEmpty {
                exhausted = true
            } else {
                page += 1
                items += fresh
            }
        } catch let challenge as ChallengeRequired {
            self.challenge = WebPage(url: challenge.url)
            exhausted = true
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
            exhausted = true
        }
    }
}

/// A source's home: its `getHome` rows (a row with an id opens all of it), and search with paging.
struct MediaSourceView: View {
    let sourceID: Int64

    @Environment(AppModel.self) private var app
    @State private var sections: [MediaHomeSection] = []
    @State private var loading = true
    @State private var error: String?
    @State private var challenge: WebPage?
    @State private var query = ""
    @State private var search = MediaPager()
    @State private var searching = false
    @State private var searchedText = ""
    @State private var searchTask: Task<Void, Never>?

    var body: some View {
        ScrollView {
            if searching {
                MediaItemGrid(sourceID: sourceID, pager: search)
            } else {
                home
            }
        }
        .themedBackground()
        .onAppear { BrowseLastUsed.recordMedia(sourceID) }
        .navigationTitle(app.media.sourceName(id: sourceID))
        .searchable(text: $query, prompt: "Search \(app.media.sourceName(id: sourceID))")
        .onSubmit(of: .search) { runSearch() }
        .task(id: query) {
            // Debounced search as you type; an empty field goes back to the home rows.
            let text = query.trimmingCharacters(in: .whitespaces)
            if text.isEmpty {
                searchTask?.cancel()
                searching = false
                searchedText = ""
                return
            }
            guard text.count >= 2 else { return }
            try? await Task.sleep(for: UnifiedSearchView.debounce)
            guard !Task.isCancelled, text != searchedText else { return }
            runSearch()
        }
        .toolbar {
            if app.media.source(id: sourceID)?.hasSettings == true {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: Route.mediaSourceSettings(id: sourceID)) {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Source settings")
                }
            }
        }
        .task { await loadHome() }
        .refreshable { await loadHome() }
        .webViewSheet(page: $challenge) { await loadHome() }
        .webViewSheet(page: $search.challenge) { runSearch() }
    }

    private var home: some View {
        LazyVStack(alignment: .leading, spacing: 22) {
            ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                VStack(alignment: .leading, spacing: 10) {
                    MediaSectionHeader(title: section.title) {
                        if let rowID = section.id {
                            NavigationLink("See all", value: Route.mediaSourceRow(
                                sourceID: sourceID,
                                rowID: rowID,
                                title: section.title
                            ))
                            .font(.subheadline.weight(.semibold))
                        }
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(section.items) { item in
                                NavigationLink(value: Route.mediaDetail(target(item))) {
                                    MediaPosterCell(title: item.title, coverURL: item.cover, subtitle: caption(item))
                                        .frame(width: 118)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
            }
        }
        .padding(.vertical, 12)
        .overlay {
            if loading, sections.isEmpty {
                ProgressView().padding(.top, 120)
            } else if let error, sections.isEmpty {
                ContentUnavailableView("Couldn't load", systemImage: "wifi.exclamationmark", description: Text(error))
                    .padding(.top, 60)
            } else if sections.isEmpty {
                ContentUnavailableView(
                    "Search to start",
                    systemImage: "magnifyingglass",
                    description: Text("This source has no home page. Search for a title.")
                )
                .padding(.top, 60)
            }
        }
    }

    private func target(_ item: MediaItem) -> MediaTarget {
        MediaTarget.from(item, sourceID: sourceID)
    }

    private func caption(_ item: MediaItem) -> String? {
        MediaItemCaption.text(item)
    }

    private func loadHome() async {
        await app.media.start()
        guard let host = await app.media.host(for: sourceID) else {
            error = "This source isn't installed."
            loading = false
            return
        }
        loading = true
        defer { loading = false }
        do {
            sections = try await host.getHome().filter { !$0.items.isEmpty }
            error = nil
        } catch let required as ChallengeRequired {
            challenge = WebPage(url: required.url)
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func runSearch() {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        searching = true
        searchedText = text
        searchTask?.cancel()
        searchTask = Task {
            await app.media.start()
            guard let host = await app.media.host(for: sourceID) else {
                search.error = "\(app.media.sourceName(id: sourceID)) isn't loaded."
                return
            }
            await search.reset { page in try await host.search(query: text, page: page) }
        }
    }
}

/// One home row, all of it, paged through `getHomePage`.
struct MediaSourceRowView: View {
    let sourceID: Int64
    let rowID: String
    let title: String

    @Environment(AppModel.self) private var app
    @State private var pager = MediaPager()

    var body: some View {
        ScrollView {
            MediaItemGrid(sourceID: sourceID, pager: pager)
        }
        .themedBackground()
        .navigationTitle(title)
        .task {
            guard pager.items.isEmpty, let host = await app.media.host(for: sourceID) else { return }
            let row = rowID
            await pager.reset { page in try await host.getHomePage(rowId: row, page: page) }
        }
        .webViewSheet(page: $pager.challenge) {
            guard let host = await app.media.host(for: sourceID) else { return }
            let row = rowID
            await pager.reset { page in try await host.getHomePage(rowId: row, page: page) }
        }
    }
}

/// A poster grid over a pager; the last cells load the next page.
struct MediaItemGrid: View {
    let sourceID: Int64
    let pager: MediaPager

    var body: some View {
        if pager.items.isEmpty, !pager.loading {
            // Not as an overlay on the grid: an empty grid has no height, so the message would not show.
            Group {
                if let error = pager.error {
                    ContentUnavailableView(
                        "Couldn't load",
                        systemImage: "exclamationmark.triangle",
                        description: Text(error)
                    )
                } else if pager.exhausted {
                    ContentUnavailableView.search
                }
            }
            .padding(.top, 60)
        }
        LazyVGrid(columns: gridColumns(size: 1), spacing: 14) {
            ForEach(pager.items) { item in
                NavigationLink(value: Route.mediaDetail(MediaTarget.from(item, sourceID: sourceID))) {
                    MediaPosterCell(title: item.title, coverURL: item.cover, subtitle: MediaItemCaption.text(item))
                }
                .buttonStyle(.plain)
                .onAppear {
                    if item.url == pager.items.last?.url {
                        Task { await pager.loadMore() }
                    }
                }
            }
        }
        .padding(16)
        if pager.loading {
            ProgressView().padding(.top, pager.items.isEmpty ? 60 : 8).padding(.bottom, 16)
        } else if let error = pager.error, !pager.items.isEmpty {
            Label(error, systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.bottom, 16)
        }
    }
}

enum MediaItemCaption {
    /// "TV · 2023", "Sub 12 · Dub 10".
    static func text(_ item: MediaItem) -> String? {
        var parts: [String] = []
        if let type = item.type {
            parts.append(type)
        }
        if let year = item.year {
            parts.append(year)
        }
        if parts.isEmpty, let sub = item.subCount {
            parts.append("Sub \(sub)")
            if let dub = item.dubCount {
                parts.append("Dub \(dub)")
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

extension MediaTarget {
    /// Media sources are anime sources (anime films included); Stremio items build their own targets.
    static func from(_ item: MediaItem, sourceID: Int64) -> MediaTarget {
        MediaTarget(sourceID: sourceID, url: item.url, title: item.title, coverURL: item.cover, kind: .anime)
    }
}
