import Foundation
import MangaData
import MediaCore

extension MediaDetailModel {
    /// A download of one of the title's stored episodes, with the page's sub/dub choice for sources that have both.
    /// Local video files are already on the device: there is nothing to download.
    func downloadItem(for episode: PlayerEpisode) -> MediaDownloadItem? {
        guard !isLocalVideo, let media, let url = episodes.first(where: { $0.id == episode.id })?.url else {
            return nil
        }
        let category: String? = isStremio ? nil : kind == .dub ? "dub" : "sub"
        return MediaDownloadItem(
            media: media,
            episode: episode,
            url: url,
            category: category,
            asMovie: showKind.usesMovieLayout
        )
    }

    /// The episode another device last watched, when its position is the one Resume continues from.
    func continueHintEpisode(_ hint: WatchContinueHint?) -> PlayerEpisode? {
        guard let hint else { return nil }
        return MediaPlaybackBuilder.playerEpisodes(episodes).first { $0.id == hint.episodeID }
    }
}

extension MediaDetailModel {
    /// The title's episodes in watching order as "Download…" sees them; queued and downloaded ones aren't queued
    /// again (a failed one is).
    var bulkDownloadEntries: [EpisodeBulkDownload.Entry] {
        let center = MediaDownloadCenter.shared
        return MediaPlaybackBuilder.playerEpisodes(episodes).map { episode in
            let phase = center.item(episodeID: episode.id)?.phase
            return EpisodeBulkDownload.Entry(
                id: episode.id,
                seen: episode.seen,
                downloaded: phase != nil && phase != .failed
            )
        }
    }

    /// The episodes a "Download…" choice queues, in watching order.
    func bulkDownloadEpisodes(_ choice: EpisodeBulkDownload) -> [PlayerEpisode] {
        playerEpisodes(choice.episodes(bulkDownloadEntries))
    }

    /// The ticked episodes, in watching order.
    var selectedDownloadEpisodes: [PlayerEpisode] {
        playerEpisodes(EpisodeBulkDownload.selected(selectedEpisodes, from: bulkDownloadEntries))
    }

    func endSelecting() {
        selectingEpisodes = false
        selectedEpisodes = []
    }

    private func playerEpisodes(_ ids: [Int64]) -> [PlayerEpisode] {
        let byID = Dictionary(
            MediaPlaybackBuilder.playerEpisodes(episodes).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return ids.compactMap { byID[$0] }
    }
}
