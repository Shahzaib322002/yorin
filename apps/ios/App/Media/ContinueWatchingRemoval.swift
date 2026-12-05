import MangaData
import MediaCore
import Observation
import SwiftUI

/// Titles removed from Continue watching (the X on a card, or "Remove from Continue watching"): hidden there only,
/// with history, progress and the library untouched, and back as soon as the title is watched again. Kept on this
/// device in `UserDefaults` beside the other per-title choices (Continue watching is rebuilt from the synced history,
/// so a hide on one device doesn't hide it elsewhere).
@MainActor
@Observable
final class ContinueWatchingStore {
    static let shared = ContinueWatchingStore()
    static let key = "media_continue_hidden"

    private(set) var hides: ContinueWatchingHides
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var now: () -> Date = Date.init

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hides = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(ContinueWatchingHides.self, from: $0) } ?? ContinueWatchingHides()
    }

    /// The cards still shown, in order.
    func visible(_ items: [MediaHistoryItem]) -> [MediaHistoryItem] {
        hides.visible(items, mediaID: { $0.media.id ?? 0 }, lastWatched: { $0.history.lastSeen })
    }

    /// Hides the title and offers Undo in the app's toast.
    func remove(_ item: MediaHistoryItem, toasts: MediaTrackToastCenter?) {
        guard let id = item.media.id else { return }
        Haptics.play(.toggle)
        // Hidden from the moment it was last watched on, so a later watch (even a second later) brings it back.
        let at = max(item.history.lastSeen, Int64(now().timeIntervalSince1970 * 1000))
        withAnimation(.snappy) { hides.hide(id, at: at) }
        save()
        toasts?.show(
            "Removed \(item.media.displayTitle) from Continue watching",
            style: .success,
            actionTitle: "Undo"
        ) { [weak self] in
            self?.undo(id)
        }
    }

    func undo(_ mediaID: Int64) {
        withAnimation(.snappy) { hides.unhide(mediaID) }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(hides) {
            defaults.set(data, forKey: Self.key)
        }
    }
}

/// The small X in a Continue watching card's corner.
struct ContinueWatchingRemoveX: View {
    let item: MediaHistoryItem

    @Environment(AppModel.self) private var app

    var body: some View {
        Button {
            ContinueWatchingStore.shared.remove(item, toasts: app.mediaTracking.toasts)
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .glassBackground(.ultraThinMaterial, solid: .black.opacity(0.6), in: Circle())
                .padding(6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remove \(item.media.displayTitle) from Continue watching")
    }
}

/// The context menu's "Remove from Continue watching".
struct ContinueWatchingRemoveButton: View {
    let item: MediaHistoryItem

    @Environment(AppModel.self) private var app

    var body: some View {
        Button("Remove from Continue watching", systemImage: "xmark.circle", role: .destructive) {
            ContinueWatchingStore.shared.remove(item, toasts: app.mediaTracking.toasts)
        }
    }
}

extension View {
    /// The X over a Continue watching card (top-right of its still).
    func continueWatchingRemovable(_ item: MediaHistoryItem) -> some View {
        overlay(alignment: .topTrailing) {
            ContinueWatchingRemoveX(item: item)
        }
    }
}
