import Foundation
import MangaData
import MediaCore
import Observation

/// One media server's home on the TV: Continue watching, Next up and the latest of each library as poster rows. A
/// poster opens the title page after the title is written to the library (the same rows the phone writes), and
/// playing goes through the normal player with the server's own stream and progress reports.
@MainActor
@Observable
final class TVServerModel {
    struct Shelf: Identifiable {
        let id: String
        let title: String
        let items: [TVItem]
    }

    enum Phase: Equatable {
        case loading
        case loaded
        case failed(String)
    }

    let server: JellyfinServerRecord
    private(set) var phase = Phase.loading
    private(set) var shelves: [Shelf] = []
    @ObservationIgnored private var cards: [String: JellyfinCard] = [:]

    init(server: JellyfinServerRecord) {
        self.server = server
    }

    func load(app: TVModel) async {
        phase = .loading
        do {
            #if DEBUG
                if TVSeed.enabled, TVSeed.serversSeeded {
                    try await TVSeed.gate()
                    shelves = TVSeed.serverShelves()
                    phase = .loaded
                    return
                }
            #endif
            let client = try app.servers.client(server.sourceID)
            let libraries = try await client.libraries()
            async let resume = (try? client.resume()) ?? []
            async let next = (try? client.nextUp()) ?? []
            var built: [Shelf] = []
            await built.append(shelf("resume", "Continue watching", resume))
            await built.append(shelf("next", "Next up", next))
            for library in libraries {
                let latest = await (try? client.latest(library.id)) ?? []
                built.append(shelf("latest.\(library.id)", "Latest in \(library.name)", latest))
            }
            shelves = built.filter { !$0.items.isEmpty }
            phase = .loaded
        } catch {
            phase = .failed(TVPlayerModel.text(error))
        }
    }

    private func shelf(_ id: String, _ title: String, _ list: [JellyfinCard]) -> Shelf {
        let items = list.map { card -> TVItem in
            let key = "srv:\(card.url):\(card.episodeID ?? "")"
            cards[key] = card
            return TVItem(
                origin: .library(0),
                title: card.title,
                poster: card.posterURL,
                still: card.posterURL,
                caption: card.caption,
                idOverride: key
            )
        }
        return Shelf(id: id, title: title, items: items)
    }

    /// The title page item for a server card: the title is read from the server and stored first.
    func resolve(_ item: TVItem, app: TVModel) async throws -> TVItem {
        guard let card = cards[item.id] else { throw JellyfinError.http(status: 404) }
        let client = try app.servers.client(server.sourceID)
        let json = try await client.item(card.url)
        guard let details = JellyfinMapping.details(base: client.base, json)
        else { throw JellyfinError.http(status: 404) }
        let list: [JellyfinEpisode] = details.kind == .tv
            ? try await client.episodes(series: card.url)
            : (JellyfinMapping.movieEpisode(json).map { [$0] } ?? [])
        let target = MediaTarget(
            sourceID: server.sourceID,
            url: card.url,
            title: card.title,
            coverURL: card.posterURL,
            kind: details.kind == .movie ? .movie : .tv
        )
        let stored = try await JellyfinEntryStore.store(details, episodes: list, target: target, database: app.database)
        guard let id = stored.media.id else { throw JellyfinError.http(status: 404) }
        return TVItem(
            origin: .library(id),
            title: details.title,
            poster: details.posterURL ?? card.posterURL,
            still: details.backdropURL,
            backdrop: details.backdropURL,
            overview: details.description
        )
    }
}
