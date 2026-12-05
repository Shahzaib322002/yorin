import MangaData
import MediaRuntime
import SwiftUI

/// Browse › Discover in Anime mode: the hero, then the rows in the user's order, and Edit Discover at the bottom.
struct DiscoverView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.navigate) private var navigate
    @State private var model = DiscoverModel()
    @State private var editing = false
    @State private var playback: PresentedPlayback?
    private var store = MediaModeStore.shared

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                ForEach(model.order, id: \.self) { id in
                    row(id)
                }
                editButton
            }
            .padding(.top, 6)
            .padding(.bottom, 24)
        }
        .refreshable { await model.reload(app: app) }
        .task(id: store.libraryVersion) { await model.start(app: app) }
        .onChange(of: app.media.installed) { Task { await model.syncSources(app: app) } }
        .onChange(of: model.preferences.adult) { Task { await model.reload(app: app) } }
        .sheet(isPresented: $editing) {
            EditDiscoverSheet(model: model)
        }
        .mediaPlayback($playback)
        .accessibilityIdentifier("discover")
    }

    @ViewBuilder
    private func row(_ id: String) -> some View {
        switch DiscoverRow(rawValue: id) {
        case .featured:
            hero
        case .continueWatching:
            continueRow
        case .airingToday:
            airingToday
        case .because:
            ForEach(model.because) { row in
                catalogRow(
                    title: "Because you watched \(row.seed.title)",
                    state: row.state,
                    retry: { model.loadBecause(row.seed) }
                )
            }
        case .genres:
            VStack(alignment: .leading, spacing: 10) {
                DiscoverHeader(title: model.title(id))
                GenreChips { genre in
                    var query = model.query(for: .popular)
                    query.genre = genre
                    navigate(.discoverGrid(title: genre, query: query))
                }
            }
        case let .some(catalog):
            catalogRow(
                title: catalog.title,
                caption: catalog == .season ? model.seasonCaption : nil,
                state: model.rows[catalog] ?? .loading,
                retry: { model.loadRow(catalog) },
                seeAll: { navigate(.discoverGrid(title: catalog.title, query: model.query(for: catalog))) }
            )
        case nil:
            if let sourceID = DiscoverLayout.sourceID(of: id) {
                sourceRow(sourceID, title: model.title(id))
            }
        }
    }

    /// A failed hero disappears; so does one without banners.
    @ViewBuilder
    private var hero: some View {
        switch model.featured {
        case let .ready(items) where !items.isEmpty: DiscoverHero(items: items)
        case .loading: DiscoverHeroSkeleton()
        default: EmptyView()
        }
    }

    @ViewBuilder
    private func catalogRow(
        title: String,
        caption: String? = nil,
        state: Loadable<[CatalogMedia]>,
        retry: @escaping () -> Void,
        seeAll: (() -> Void)? = nil
    ) -> some View {
        switch state {
        case let .ready(items) where items.isEmpty:
            EmptyView()
        case let .ready(items):
            VStack(alignment: .leading, spacing: 10) {
                DiscoverHeader(title: title, caption: caption, seeAll: seeAll)
                CatalogPosterRow(items: items)
            }
        case .loading:
            VStack(alignment: .leading, spacing: 10) {
                DiscoverHeader(title: title, caption: caption)
                PosterRowSkeleton()
            }
        case .failed:
            RowFailedLine(title: title, retry: retry)
        }
    }

    @ViewBuilder
    private var continueRow: some View {
        if !ContinueWatchingStore.shared.visible(model.continueWatching).isEmpty {
            continueCards
        }
    }

    private var continueCards: some View {
        VStack(alignment: .leading, spacing: 10) {
            DiscoverHeader(title: DiscoverRow.continueWatching.title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(ContinueWatchingStore.shared.visible(model.continueWatching)) { item in
                        Button {
                            resume(item)
                        } label: {
                            ContinueWatchingCard(item: item)
                        }
                        .buttonStyle(.plain)
                        .continueWatchingRemovable(item)
                        .contextMenu {
                            Button("Details", systemImage: "info.circle") { navigate(.mediaDetail(item.target)) }
                            ContinueWatchingRemoveButton(item: item)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    @ViewBuilder
    private var airingToday: some View {
        let title = DiscoverRow.airingToday.title
        switch model.airingToday {
        case .loading:
            VStack(alignment: .leading, spacing: 10) {
                DiscoverHeader(title: title)
                PosterRowSkeleton()
            }
        case .failed:
            RowFailedLine(title: title) { model.loadAiringToday() }
        case let .ready(entries):
            VStack(alignment: .leading, spacing: 10) {
                DiscoverHeader(title: title) { navigate(.schedule) }
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    let ordered = ScheduleModel.todayOrder(entries, now: context.date)
                    if ordered.isEmpty {
                        Text("Nothing else airs today.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 16)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 12) {
                                ForEach(ordered) { entry in
                                    CatalogPosterButton(
                                        media: entry.media,
                                        caption: ScheduleModel.posterCaption(entry, now: context.date)
                                    )
                                    .frame(width: DiscoverMetrics.posterWidth)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func sourceRow(_ sourceID: Int64, title: String) -> some View {
        switch model.sources[sourceID] {
        case nil:
            EmptyView()
        case .loading:
            VStack(alignment: .leading, spacing: 10) {
                DiscoverHeader(title: title)
                PosterRowSkeleton()
            }
        case .failed:
            RowFailedLine(title: title) { model.loadSource(sourceID, app: app) }
        case let .ready(latest) where latest.items.isEmpty:
            EmptyView()
        case let .ready(latest):
            VStack(alignment: .leading, spacing: 10) {
                DiscoverHeader(title: title, caption: latest.title, seeAll: latest.rowID.map { rowID in
                    { navigate(.mediaSourceRow(sourceID: sourceID, rowID: rowID, title: latest.title)) }
                })
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(latest.items) { item in
                            NavigationLink(value: Route.mediaDetail(MediaTarget.from(item, sourceID: sourceID))) {
                                MediaPosterCell(
                                    title: item.title,
                                    coverURL: item.cover,
                                    subtitle: MediaItemCaption.text(item)
                                )
                                .frame(width: DiscoverMetrics.posterWidth)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    private var editButton: some View {
        Button {
            editing = true
        } label: {
            Label("Edit Discover", systemImage: "slider.horizontal.3")
                .font(.subheadline.weight(.semibold))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
        .accessibilityIdentifier("discover.edit")
    }

    private func resume(_ item: MediaHistoryItem) {
        Task {
            do {
                try await CardPlay.resume(
                    item, app: app, incognito: preferences.incognitoMode, navigate: navigate
                ) { playback = $0 }
            } catch {
                navigate(.mediaDetail(item.target))
            }
        }
    }
}
