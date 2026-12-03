import Foundation
import UserNotifications

/// What new-episode notifications say, apart from posting them so it can be tested.
enum MediaUpdateNotificationText {
    /// "E13", "E12.5", or the name when the episode has no number.
    static func episodeLabel(_ episode: UpdatedMedia.Episode) -> String {
        guard episode.number >= 0 else { return episode.name }
        return MediaTimeText.episodeLabel(number: episode.number, season: nil)
    }

    /// "E13", or "E13 · and 1 more" for the newest of several.
    static func body(_ media: UpdatedMedia) -> String {
        guard let newest = media.episodes.first else { return "" }
        let more = media.episodes.count - 1
        return more > 0 ? "\(episodeLabel(newest)) · and \(more) more" : episodeLabel(newest)
    }

    /// "3 new episodes" with up to five titles, nil when nothing is new.
    static func summary(_ updated: [UpdatedMedia]) -> (title: String, body: String)? {
        let updated = updated.filter { !$0.episodes.isEmpty }
        guard !updated.isEmpty else { return nil }
        let total = updated.reduce(0) { $0 + $1.episodes.count }
        let title = total == 1 ? "1 new episode" : "\(total) new episodes"
        let body = updated.prefix(5).map { "\($0.title) (\($0.episodes.count))" }.joined(separator: ", ")
            + (updated.count > 5 ? " and \(updated.count - 5) more" : "")
        return (title, body)
    }
}

/// Posts new-episode notifications in the style of the manga `UpdateNotifier`: a summary, plus one per title when
/// there are few enough to read them all. Tapping one opens the app.
@MainActor
enum MediaUpdateNotifier {
    static func post(_ updated: [UpdatedMedia]) async {
        let aliases = TitleAliases.shared
        let updated = updated.filter { !$0.episodes.isEmpty }.map { media in
            var media = media
            media.title = aliases.display(media.title, kind: TitleAliases.kind(media.kind))
            return media
        }
        guard let summary = MediaUpdateNotificationText.summary(updated) else { return }
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = summary.title
        content.body = summary.body
        content.threadIdentifier = "media-update"
        try? await center.add(UNNotificationRequest(identifier: "media-update", content: content, trigger: nil))
        guard updated.count <= UpdateNotificationText.perSeriesLimit else { return }
        for media in updated {
            let content = UNMutableNotificationContent()
            content.title = media.title
            content.body = MediaUpdateNotificationText.body(media)
            content.threadIdentifier = "media-update-\(media.mediaID)"
            let identifier = "media-update-\(media.mediaID)-\(media.episodes.first?.id ?? 0)"
            try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
        }
    }
}
