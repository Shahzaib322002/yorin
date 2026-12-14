import MangaData
import MediaCore
import SwiftUI

/// A media server's libraries as poster rows. Select a poster to open its title page.
struct TVServerView: View {
    let server: JellyfinServerRecord
    @Environment(TVModel.self) private var app
    @Environment(\.tvOpen) private var open
    @State private var model: TVServerModel
    @State private var failure: String?
    @State private var opening = false

    init(server: JellyfinServerRecord) {
        self.server = server
        _model = State(initialValue: TVServerModel(server: server))
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: TVTheme.space3) {
                TVHeader(title: server.name, subtitle: server.subtitle)
                    .padding(.leading, TVTheme.contentInset)
                    .padding(.top, TVTheme.safeVertical)
                switch model.phase {
                case .loading:
                    TVSkeletonRow(style: .poster)
                    TVSkeletonRow(style: .poster)
                case let .failed(message):
                    TVErrorState(
                        what: "Couldn't load \(server.name)",
                        detail: message,
                        retry: { Task { await model.load(app: app) } }
                    )
                case .loaded:
                    if model.shelves.isEmpty {
                        TVEmptyState(
                            systemImage: "externaldrive",
                            title: "Nothing here yet",
                            detail: "This account has no movies or shows on \(server.name).",
                            actionTitle: "Reload"
                        ) { Task { await model.load(app: app) } }
                    }
                    ForEach(model.shelves) { shelf in
                        TVRow(key: shelf.id, title: shelf.title, items: shelf.items)
                    }
                }
                if let failure {
                    TVInlineError(message: failure)
                        .padding(.leading, TVTheme.contentInset)
                        .padding(.trailing, TVTheme.safeSide)
                }
            }
            .padding(.bottom, TVTheme.safeVertical)
        }
        .environment(\.tvOpen) { openServerItem($0) }
        .environment(\.tvPlay) { openServerItem($0) }
        .task { await model.load(app: app) }
    }

    private func openServerItem(_ item: TVItem) {
        guard !opening else { return }
        opening = true
        Task {
            defer { opening = false }
            do {
                failure = nil
                try await open(model.resolve(item, app: app))
            } catch {
                failure = "Couldn't open \(item.title): \(TVPlayerModel.text(error))"
            }
        }
    }
}
