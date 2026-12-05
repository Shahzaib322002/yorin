import MediaCore
import Observation
import SwiftUI

/// Library with a server chip picked: that server's own movies or shows for the section (Movies & TV follows the
/// shelf; Anime takes the server's anime libraries), paged as it scrolls like the server page. Titles already saved in
/// Yorin carry the In library mark. When the server can't be reached it says so, with Open <server>.
struct ServerLibraryGrid: View {
    let server: LibraryServer
    let section: ServerLibrarySection
    /// URLs of the titles from this server that are in the Yorin library.
    let saved: Set<String>

    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @State private var model = ServerLibraryModel()

    var body: some View {
        Group {
            if let error = model.error, model.pager.cards.isEmpty {
                message(
                    "Couldn't load \(server.name)",
                    systemImage: "wifi.exclamationmark",
                    detail: error,
                    retry: true
                )
            } else if model.pager.cards.isEmpty, model.pager.isComplete, model.started {
                message(
                    "No \(section.noun) on \(server.name)",
                    systemImage: "server.rack",
                    detail: "Its libraries have none for this section.",
                    retry: false
                )
            } else {
                LazyVGrid(columns: gridColumns(size: 1), spacing: 14) {
                    ForEach(model.pager.cards, id: \.url) { card in
                        MediaServerPoster(sourceID: server.sourceID, card: card, inLibrary: saved.contains(card.url))
                            .onAppear {
                                if card.url == model.pager.cards.last?.url {
                                    Task { await model.loadMore(app: app, sourceID: server.sourceID) }
                                }
                            }
                    }
                }
                .padding(.horizontal, 16)
                if model.loading || !model.started {
                    ProgressView().frame(maxWidth: .infinity).padding()
                }
            }
        }
        .task(id: "\(server.sourceID)-\(section.rawValue)") {
            await model.start(app: app, sourceID: server.sourceID, section: section)
        }
        .accessibilityIdentifier("library.serverGrid")
    }

    private func message(_ title: String, systemImage: String, detail: String, retry: Bool) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(detail)
        } actions: {
            Button("Open \(server.name)") { navigate(.mediaServer(sourceID: server.sourceID)) }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
            if retry {
                Button("Try again") {
                    Task { await model.start(app: app, sourceID: server.sourceID, section: section, force: true) }
                }
            }
        }
        .padding(.top, 20)
    }
}

/// The chip's pages: the server's libraries, then a page at a time through the ones the section needs.
@MainActor
@Observable
final class ServerLibraryModel {
    private(set) var pager = ServerLibraryPager(parents: [])
    private(set) var loading = false
    private(set) var started = false
    private(set) var error: String?
    @ObservationIgnored private var section = ServerLibrarySection.moviesAndShows
    @ObservationIgnored private var key = ""

    func start(app: AppModel, sourceID: Int64, section: ServerLibrarySection, force: Bool = false) async {
        let key = "\(sourceID)-\(section.rawValue)"
        guard force || key != self.key else { return }
        self.key = key
        self.section = section
        started = false
        error = nil
        pager = ServerLibraryPager(parents: [])
        do {
            let client = try app.media.jellyfin.client(sourceID)
            let libraries = try await client.libraries()
            pager = ServerLibraryPager(parents: ServerLibraryBrowse.parents(libraries, section: section))
            started = true
            LibraryServerStatusStore.shared.markReachable(sourceID)
            await loadMore(app: app, sourceID: sourceID)
        } catch {
            started = true
            pager.stop()
            self.error = error.localizedDescription
            LibraryServerStatusStore.shared.markFailed(sourceID, error: error)
        }
    }

    /// The next page; a library that ran out moves on to the next one in the same call, so the grid keeps filling.
    func loadMore(app: AppModel, sourceID: Int64) async {
        guard !loading, started else { return }
        loading = true
        defer { loading = false }
        let before = pager.cards.count
        while let next = pager.next, pager.cards.count == before {
            do {
                let client = try app.media.jellyfin.client(sourceID)
                let page = try await client.library(next.parent, types: section.itemTypes, start: next.start)
                pager.receive(page.cards, total: page.total)
            } catch {
                if !(error is CancellationError) {
                    self.error = error.localizedDescription
                }
                pager.stop()
            }
        }
    }
}
