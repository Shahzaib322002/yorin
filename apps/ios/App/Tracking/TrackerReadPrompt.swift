import MangaData
import SwiftUI

/// The manga page's side of two-way tracking: refreshes the linked entries when the page opens,
/// then, when a tracker is further along than the chapters read here, offers to catch up (Ask)
/// or does it and says so (Always). A small card above the read button, never a modal.
struct TrackerReadPrompt: View {
    let mangaID: Int64
    /// Chapters read here; the offer is worked out again when it changes.
    let readCount: Int

    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offer: Offer?
    @State private var done: String?
    @State private var refreshed = false

    private struct Offer: Equatable {
        let progress: Double
        let count: Int
        let tracker: TrackerID?
    }

    var body: some View {
        VStack(spacing: 8) {
            if let offer {
                card(offer)
            } else if let done {
                doneCard(done)
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: offer)
        .animation(reduceMotion ? nil : .snappy, value: done)
        .task(id: Key(revision: app.tracking.trackRevision, readCount: readCount)) { await evaluate() }
    }

    private struct Key: Equatable {
        let revision: Int
        let readCount: Int
    }

    private func evaluate() async {
        if !refreshed {
            refreshed = true
            await app.tracking.refresh(mangaID: mangaID, app: app)
        }
        let tracks = await (try? app.database.tracks(mangaID: mangaID)) ?? []
        guard !tracks.isEmpty else {
            offer = nil
            return
        }
        switch await app.tracking.readDecision(mangaID: mangaID, app: app, interactive: true) {
        case .nothing:
            offer = nil
        case .markRead:
            offer = nil
            let count = await app.tracking.syncReadFromTrackers(mangaID: mangaID, app: app)
            if count > 0 {
                let source = TrackerReadDecision.leader(tracks)?.name ?? "trackers"
                show("Marked \(Self.chapters(count)) read from \(source)")
            }
        case let .ask(progress, count):
            offer = Offer(progress: progress, count: count, tracker: TrackerReadDecision.leader(tracks))
        }
    }

    private func accept(_ offer: Offer) {
        self.offer = nil
        Task {
            let count = await app.tracking.syncReadFromTrackers(mangaID: mangaID, app: app)
            if count > 0 {
                Haptics.play(.success)
                show("Marked \(Self.chapters(count)) up to \(Self.number(offer.progress)) as read")
            }
        }
    }

    private func dismiss(_ offer: Offer) {
        self.offer = nil
        app.tracking.dismissReadPrompt(mangaID: mangaID, progress: offer.progress)
    }

    private func show(_ message: String) {
        done = message
        AccessibilityNotification.Announcement(message).post()
        Task {
            try? await Task.sleep(for: .seconds(UIAccessibility.isVoiceOverRunning ? 8 : 4))
            if done == message {
                done = nil
            }
        }
    }

    // MARK: Cards

    private func card(_ offer: Offer) -> some View {
        HStack(spacing: 12) {
            if let tracker = offer.tracker {
                TrackerLogo(tracker: tracker, size: 30)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("\(offer.tracker?.name ?? "Your tracker") is at chapter \(Self.number(offer.progress))")
                    .font(.subheadline.weight(.semibold))
                Text("\(Self.chapters(offer.count)) ahead of what's read here")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button("Mark read") { accept(offer) }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
            Button {
                dismiss(offer)
            } label: {
                Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Not now")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassBackground(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        .padding(.horizontal)
        .toastTransition()
        .accessibilityElement(children: .contain)
    }

    private func doneCard(_ message: String) -> some View {
        Label(message, systemImage: "checkmark.circle.fill")
            .font(.subheadline)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .glassBackground(in: Capsule())
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
            .toastTransition()
    }

    private static func chapters(_ count: Int) -> String {
        count == 1 ? "1 chapter" : "\(count) chapters"
    }

    private static func number(_ chapter: Double) -> String {
        chapter.rounded() == chapter ? String(Int(chapter)) : String(chapter)
    }
}
