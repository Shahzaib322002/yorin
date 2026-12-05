import MangaData
import SwiftUI

/// A title to open: where it lives, plus what the list already knows so the detail page draws at once.
struct MediaTarget: Hashable, Sendable {
    var sourceID: Int64
    var url: String
    var title: String
    var coverURL: String?
    var kind: MediaKind = .anime
}

/// The media tabs' first pages.
struct MediaTabContent: View {
    let tab: RootView.Tab
    let mode: MediaMode

    var body: some View {
        switch tab {
        case .library: MediaLibraryView(mode: mode)
        case .recents: MediaRecentsView(mode: mode).navigationTitle("Recents")
        case .browse: BrowseScreen(mode: mode)
        case .search: ScopedSearchView(mode: mode)
        case .settings: SettingsView()
        }
    }
}

/// Pages for the media routes.
struct MediaRouteDestination: View {
    let route: Route

    var body: some View {
        switch route {
        case let .mediaDetail(target): MediaDetailView(target: target)
        case let .mediaSource(id): MediaSourceView(sourceID: id)
        case let .mediaSourceRow(sourceID, rowID, title):
            MediaSourceRowView(sourceID: sourceID, rowID: rowID, title: title)
        case let .mediaSourceSettings(id): MediaSourceSettingsView(sourceID: id)
        case let .mediaAniList(id, title, cover): AniListInfoView(anilistID: id, title: title, cover: cover)
        case let .catalogInfo(media): CatalogInfoView(media: media)
        case let .discoverGrid(title, query): DiscoverGridView(title: title, query: query)
        case .schedule: ScheduleView()
        case let .tvCatalog(query): TVCatalogGridView(query: query)
        case let .stremioAddon(key): StremioAddonPage(key: key)
        case let .mediaServer(sourceID): MediaServerView(sourceID: sourceID)
        case let .mediaShare(sourceID, path): ShareFolderView(sourceID: sourceID, path: path)
        default: EmptyView()
        }
    }
}
