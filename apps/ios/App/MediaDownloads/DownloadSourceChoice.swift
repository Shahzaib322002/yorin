import Foundation
import MediaCore
import Observation

/// The source picked in "Download from…", per media id: later episodes download from it without asking, until the
/// viewer changes it ("Change download source"). Separate from `StreamMemory` (what Play used last).
@MainActor
@Observable
final class DownloadSourceMemory {
    static let shared = DownloadSourceMemory()
    private static let key = "media_download_source"

    @ObservationIgnored private let defaults: UserDefaults?
    private var labels: [String: String]

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        labels = defaults?.dictionary(forKey: Self.key) as? [String: String] ?? [:]
    }

    func label(mediaID: Int64?) -> String? {
        mediaID.flatMap { labels[String($0)] }
    }

    func remember(_ label: String?, mediaID: Int64?) {
        guard let mediaID else { return }
        labels[String(mediaID)] = label.flatMap { $0.isEmpty ? nil : $0 }
        defaults?.set(labels, forKey: Self.key)
    }

    func forget(mediaID: Int64?) {
        remember(nil, mediaID: mediaID)
    }
}

extension MediaDetailModel {
    /// Stremio titles choose where to download from (their add-ons mix web streams, debrid and torrents); sources
    /// and media servers have one kind of stream and download straight away.
    var choosesDownloadSource: Bool {
        isStremio
    }

    /// The first download of a Stremio title asks "Download from…"; later ones use the remembered source.
    var needsDownloadSourceChoice: Bool {
        choosesDownloadSource && DownloadSourceMemory.shared.label(mediaID: media?.id) == nil
    }
}

extension MediaDetailModel {
    /// Downloads' loader for Stremio items: the add-ons' web streams, TorBox and Real-Debrid links for the torrents
    /// those services have cached (resolved when the download starts) and the remaining torrents as `magnet:`
    /// entries, which never download but let a failure say "only torrents were found".
    static func stremioDownloadLoader(hub: StremioHub) -> MediaPlaybackBuilder.StreamLoader {
        { url, _ in
            guard let ref = StremioRef.parse(url) else { return [] }
            let result = await hub.streams(type: ref.type, videoID: ref.id)
            let offers = await TorBoxService.shared.offers(result.torrents, episode: Self.episode(of: ref))
            let realDebrid = await RealDebridService.shared.offers(offers.rest, episode: Self.episode(of: ref))
            let torrents = realDebrid.rest.map { torrent in
                MediaStream(url: "magnet:?xt=urn:btih:\(torrent.infoHash)", label: torrent.addonName)
            }
            let uncounted = max(0, result.hiddenTorrents - result.torrents.count)
            let unknown = (0 ..< uncounted).map { _ in MediaStream(url: "magnet:?", label: "torrent") }
            return result.streams + offers.streams + realDebrid.streams + torrents + unknown
        }
    }
}
