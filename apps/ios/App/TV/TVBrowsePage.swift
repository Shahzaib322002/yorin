import SwiftUI

/// Home, Anime and Movies & TV share this layout: the hero, then the rows in their real shape while they load.
struct TVBrowsePage: View {
    let mode: TVMode
    let title: String

    @Environment(TVModel.self) private var model
    @Environment(\.tvOpen) private var open

    var browse: TVBrowseModel {
        model.browse(mode)
    }

    private var reachability: TVReachability {
        model.reachability
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: TVTheme.space2) {
                content
            }
            .padding(.bottom, TVTheme.safeVertical)
        }
        .overlay(alignment: .topTrailing) {
            if !reachability.online {
                TVOfflineBanner()
                    .padding(.top, TVTheme.safeVertical)
                    .padding(.trailing, TVTheme.safeSide)
            }
        }
        .task { await browse.start(database: model.database) }
        .onChange(of: model.counts) { _, _ in Task { await browse.refreshLibrary() } }
    }

    @ViewBuilder
    private var content: some View {
        if browse.failedEntirely {
            TVErrorState(
                what: "Couldn't load \(title)",
                detail: reachability.online ? "Check your connection and try again." : "You're offline.",
                retry: browse.retryAll
            )
            .frame(maxWidth: .infinity, minHeight: 700)
        } else {
            hero
            ForEach(browse.rows) { row in
                rowView(row)
            }
            if browse.started, !browse.hasAnyContent, !browse.rows.contains(where: \.load.isLoading) {
                TVEmptyState(
                    systemImage: "film.stack",
                    title: "Nothing to show yet",
                    detail: "Add titles to your library and they appear here.",
                    actionTitle: "Try again",
                    action: browse.retryAll
                )
            }
        }
    }

    @ViewBuilder
    private var hero: some View {
        if mode == .home, model.libraryIsEmpty {
            TVGetLibraryHero()
        } else if !browse.hero.isEmpty {
            TVHero(items: browse.hero)
        } else if !browse.started || browse.isLoadingHero {
            TVSkeletonHero()
        } else {
            TVHeader(title: title)
                .padding(.leading, TVTheme.contentInset)
                .padding(.top, TVTheme.safeVertical + TVTheme.space3)
                .padding(.bottom, TVTheme.space2)
        }
    }

    @ViewBuilder
    private func rowView(_ row: TVRowState) -> some View {
        switch row.load {
        case .loading:
            if !row.isLibraryRow {
                TVSkeletonRow(style: row.style)
            }
        case let .failed(message):
            TVRowError(title: row.title, what: message) { browse.retry(row.key) }
        case let .ready(items):
            if !items.isEmpty {
                TVRow(
                    key: row.key,
                    title: row.title,
                    items: items,
                    style: row.style,
                    resumes: row.kind == .continueWatching,
                    actions: { actions(for: $0, in: row) }
                )
            }
        }
    }

    private func actions(for item: TVItem, in row: TVRowState) -> [TVCardAction] {
        guard row.kind == .continueWatching else { return [] }
        return [
            TVCardAction(title: "Open page", systemImage: "info.circle") { open(item) },
            TVCardAction(title: "Remove from Continue watching", systemImage: "xmark.circle", destructive: true) {
                TVContinueHides.hide(item, lastSeen: 0)
                Task { await browse.refreshLibrary() }
            },
        ]
    }
}

private extension TVRowState {
    var isLibraryRow: Bool {
        kind == .continueWatching || kind == .library
    }
}
