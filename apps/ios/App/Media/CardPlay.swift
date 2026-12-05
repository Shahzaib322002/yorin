import MangaData
import MediaCore
import SwiftUI

/// Continue watching cards, Recents and Updates: Play as Settings → Watching → When I press Play says
/// (`PlayPress.decide`), the same as on a title page. Where to watch lives on the title page, so asking opens the
/// page with Where to watch on top (`PendingPlayAsk`).
@MainActor
enum CardPlay {
    /// `build` makes the player's session as the card always did (resume, or the update's episode).
    static func press(
        media: MediaRecord,
        episodeID: Int64?,
        target: MediaTarget,
        app: AppModel,
        navigate: NavigateAction,
        present: @escaping @MainActor (PresentedPlayback?) -> Void,
        build: () async throws -> PresentedPlayback
    ) async throws {
        let remembered = LastSourcePlay.remembered(
            app: app,
            mediaID: media.id,
            entryURL: media.url,
            isStremio: media.sourceID == MediaRecord.stremioSourceID
        )
        switch PlayPress.decide(PlayerSettings.shared.playPress, remembered: remembered) {
        case .playBest:
            let presented = try await build()
            present(presented)
        case let .ask(note):
            ask(target: target, episodeID: episodeID, note: note, navigate: navigate)
        case let .playFrom(source):
            let presented = try await build()
            switch await LastSourcePlay.lock(presented.session, to: source) {
            case let .ask(note):
                ask(target: target, episodeID: episodeID, note: note, navigate: navigate)
            case var .play(session):
                session.callbacks.onSourceFailed = { failed, source in
                    present(nil)
                    Task {
                        try? await Task.sleep(for: .milliseconds(700))
                        ask(
                            target: target,
                            episodeID: failed.id,
                            note: PlayPress.failedNote(source),
                            navigate: navigate
                        )
                    }
                }
                present(PresentedPlayback(session: session))
            }
        }
    }

    /// A Continue watching card or history row: resumes the history's episode.
    static func resume(
        _ item: MediaHistoryItem,
        app: AppModel,
        incognito: Bool,
        navigate: NavigateAction,
        present: @escaping @MainActor (PresentedPlayback?) -> Void
    ) async throws {
        try await press(
            media: item.media,
            episodeID: item.episode.id,
            target: item.target,
            app: app,
            navigate: navigate,
            present: present
        ) {
            try await MediaPlaybackBuilder.resume(item, app: app, incognito: incognito)
        }
    }

    /// A new episode in Updates.
    static func play(
        _ item: MediaUpdateItem,
        app: AppModel,
        incognito: Bool,
        navigate: NavigateAction,
        present: @escaping @MainActor (PresentedPlayback?) -> Void
    ) async throws {
        try await press(
            media: item.media,
            episodeID: item.episode.id,
            target: item.target,
            app: app,
            navigate: navigate,
            present: present
        ) {
            try await MediaPlaybackBuilder.play(item, app: app, incognito: incognito)
        }
    }

    private static func ask(target: MediaTarget, episodeID: Int64?, note: String?, navigate: NavigateAction) {
        PendingPlayAsk.shared.request = PendingPlayAsk.Request(
            sourceID: target.sourceID,
            url: target.url,
            episodeID: episodeID,
            note: note
        )
        navigate(.mediaDetail(target))
    }
}

/// Where to watch asked for from outside the title page (a Continue watching card): the page opens it once loaded.
@MainActor
final class PendingPlayAsk {
    static let shared = PendingPlayAsk()

    struct Request {
        let sourceID: Int64
        let url: String
        let episodeID: Int64?
        let note: String?
    }

    var request: Request?

    /// The request for this title, once.
    func take(sourceID: Int64, url: String) -> Request? {
        guard let request, request.sourceID == sourceID, request.url == url else { return nil }
        self.request = nil
        return request
    }
}
