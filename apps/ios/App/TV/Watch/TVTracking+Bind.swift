import Foundation
import MangaData
import MediaCore

extension MediaTrackingManager {
    /// iOS asks "Track on AniList?" a moment after an untracked title starts. The remote can't answer a toast, so the
    /// TV binds it from the title's ids and says so (once per title); when no id matches nothing is linked, and the
    /// phone's tracking sheet finds the entry.
    func bindOnPlay(mediaID: Int64, incognito: Bool) async {
        guard !incognito, updateMode != .never, !store.data.promptDismissed.contains(mediaID) else { return }
        let trackers = await loggedInTrackers(for: kind(mediaID: mediaID))
        guard !trackers.isEmpty, await tracks(mediaID: mediaID).isEmpty else { return }
        store.dismissPrompt(mediaID: mediaID)
        let bound = await autoBind(mediaID: mediaID)
        if !bound.isEmpty {
            toasts.show("Tracking on \(bound.map(\.name).joined(separator: " & "))", style: .success)
        }
    }
}
