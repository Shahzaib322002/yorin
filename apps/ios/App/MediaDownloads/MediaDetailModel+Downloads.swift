import Foundation
import MangaData
import MediaCore

extension MediaDetailModel {
    /// A download of one of the title's stored episodes, with the page's sub/dub choice for sources that have both.
    func downloadItem(for episode: PlayerEpisode) -> MediaDownloadItem? {
        guard let media, let url = episodes.first(where: { $0.id == episode.id })?.url else { return nil }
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
