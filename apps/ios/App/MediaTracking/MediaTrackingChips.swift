import MangaData
import SwiftUI

/// The detail page's tracking row: a chip per linked tracker ("[AL] Watching · 5/28 · ★8 ✓", with synced /
/// syncing / queued / failed), "+ Track" when nothing is linked, and the catch-up card when a tracker is ahead.
/// Pulls the entries when the page opens.
struct MediaTrackingStrip: View {
    let mediaID: Int64
    let title: String
    /// Called after the catch-up marks episodes watched, so the page reloads its rows.
    var episodesChanged: () -> Void = {}

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @State private var tracks: [MediaTrackRecord] = []
    @State private var showingSheet = false
    @State private var failedChip: MediaTrackRecord?
    @State private var loggingIn = false
    @State private var binding = false
    /// The title's kind, read from its row: which trackers it uses and how progress reads.
    @State private var kind: MediaKind = .anime

    private var tracking: MediaTrackingManager {
        app.mediaTracking
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let offer = tracking.catchUpOffers[mediaID] {
                catchUpCard(offer)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(tracks, id: \.trackerID) { track in
                        chip(track)
                    }
                    if tracks.isEmpty {
                        addChip
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .task(id: tracking.revision) {
            kind = await tracking.kind(mediaID: mediaID)
            tracks = await tracking.tracks(mediaID: mediaID)
        }
        .task(id: mediaID) { await tracking.pull(mediaID: mediaID, interactive: true) }
        .onChange(of: tracking.sheetRequest, initial: true) { _, request in
            if request == mediaID {
                tracking.sheetRequest = nil
                showingSheet = true
            }
        }
        .sheet(isPresented: $showingSheet) {
            MediaTrackingSheet(mediaID: mediaID, title: title, kind: kind).formSheetSizing()
        }
        .sheet(isPresented: $loggingIn) {
            NavigationStack {
                TrackingSettingsView(showsLibraryTracking: false)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { loggingIn = false }
                        }
                    }
            }
        }
        .confirmationDialog(
            failedChip.map { "\($0.tracker?.name ?? "Tracker") didn't update" } ?? "",
            isPresented: Binding { failedChip != nil } set: {
                if !$0 {
                    failedChip = nil
                }
            },
            titleVisibility: .visible,
            presenting: failedChip
        ) { track in
            if case .failed(_, true) = tracking.state(mediaID: mediaID, trackerID: track.trackerID) {
                Button("Log in again") { loggingIn = true }
            }
            Button("Retry") { Task { await tracking.retry(mediaID: mediaID, trackerID: track.trackerID) } }
            Button("Open tracking") { showingSheet = true }
        } message: { track in
            if case let .failed(message, _) = tracking.state(mediaID: mediaID, trackerID: track.trackerID) {
                Text(message)
            }
        }
    }

    // MARK: Chips

    private func chip(_ track: MediaTrackRecord) -> some View {
        let tracker = track.tracker ?? .aniList
        let state = tracking.state(mediaID: mediaID, trackerID: track.trackerID)
        return Button {
            if case .failed = state {
                failedChip = track
            } else {
                showingSheet = true
            }
        } label: {
            HStack(spacing: 6) {
                Text(tracker.shortName)
                    .font(.caption2.weight(.heavy))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(tracker.logoColor == .clear ? palette.primary : tracker.logoColor, in: Capsule())
                    .foregroundStyle(.white)
                Text(Self.chipText(track, kind: kind, scoreLabel: MediaTrackRules.scoreLabel(
                    track.score, tracker: tracker, aniListFormat: app.tracking.aniListScoreFormat
                )))
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                stateIcon(state)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.primary.opacity(0.07), in: Capsule())
            .overlay {
                if case .failed = state {
                    Capsule().strokeBorder(.red.opacity(0.7), lineWidth: 1)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(tracker.name): \(Self.chipText(track, kind: kind, scoreLabel: nil)), \(Self.spoken(state))"
        )
        .accessibilityIdentifier("media-track-chip-\(tracker.shortName)")
    }

    @ViewBuilder
    private func stateIcon(_ state: MediaTrackSyncState) -> some View {
        switch state {
        case .synced:
            Image(systemName: "checkmark").font(.caption2.weight(.bold)).foregroundStyle(.green)
        case .syncing:
            ProgressView().controlSize(.mini)
        case .queued:
            Image(systemName: "clock").font(.caption2.weight(.bold)).foregroundStyle(.orange)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill").font(.caption2).foregroundStyle(.red)
        }
    }

    private var addChip: some View {
        Button {
            addTracking()
        } label: {
            HStack(spacing: 4) {
                if binding {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "plus")
                }
                Text("Track")
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.primary.opacity(0.07), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(binding)
        .accessibilityIdentifier("media-track-add")
    }

    /// Binds from the title's ids when it can; otherwise the sheet's search.
    private func addTracking() {
        guard !tracking.loggedInTrackers(for: kind).isEmpty else {
            showingSheet = true
            return
        }
        binding = true
        Task {
            let bound = await tracking.autoBind(mediaID: mediaID)
            binding = false
            if bound.isEmpty {
                showingSheet = true
            } else {
                Haptics.play(.success)
                tracking.toasts.show("Tracking on \(bound.map(\.name).joined(separator: " & "))", style: .success)
            }
        }
    }

    private func catchUpCard(_ offer: MediaTrackingManager.CatchUpOffer) -> some View {
        HStack(spacing: 12) {
            TrackerLogo(tracker: offer.tracker, size: 30)
            Text(offer.message)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Mark watched") {
                Task {
                    let count = await tracking.acceptCatchUp(mediaID: mediaID)
                    if count > 0 {
                        Haptics.play(.success)
                        episodesChanged()
                    }
                }
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            Button {
                tracking.dismissCatchUp(mediaID: mediaID)
            } label: {
                Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Not now")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassBackground(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 16)
        .accessibilityElement(children: .contain)
    }

    // MARK: Text

    /// "Watching · 5/28 · ★8"; a show "Watching · S1E5"; a movie only its status.
    static func chipText(_ track: MediaTrackRecord, kind: MediaKind = .anime, scoreLabel: String?) -> String {
        let tracker = track.tracker ?? .aniList
        var parts = [track.animeStatus.title(for: tracker)]
        switch kind {
        case .movie:
            break
        case .tv:
            if let label = TVEpisodeCode.label(track.progress) {
                parts.append(label)
            }
        case .anime, .other:
            parts.append(track.totalEpisodes > 0 ? "\(track.progress)/\(track.totalEpisodes)" : "\(track.progress)")
        }
        if let scoreLabel {
            parts.append(scoreLabel)
        }
        return parts.joined(separator: " · ")
    }

    static func spoken(_ state: MediaTrackSyncState) -> String {
        switch state {
        case .synced: "synced"
        case .syncing: "syncing"
        case .queued: "waiting to sync"
        case .failed: "sync failed"
        }
    }
}

/// The poster's dot: the tracker's letter on the status colour, with a red ring when the last sync failed.
struct MediaTrackBadgeView: View {
    let badge: MediaTrackBadge

    var body: some View {
        Text(badge.tracker.initial)
            .font(.system(size: 9, weight: .heavy))
            .foregroundStyle(.white)
            .frame(width: 16, height: 16)
            .background(Self.color(badge.status), in: Circle())
            .overlay {
                if badge.failed {
                    Circle().strokeBorder(.red, lineWidth: 2).padding(-2)
                }
            }
            .shadow(color: .black.opacity(0.3), radius: 2)
            .accessibilityLabel("\(badge.tracker.name): \(badge.status.title(for: badge.tracker))"
                + (badge.failed ? ", sync failed" : ""))
    }

    static func color(_ status: AnimeStatus) -> Color {
        switch status {
        case .watching, .rewatching: .blue
        case .completed: .green
        case .onHold: .orange
        case .dropped: .gray
        case .planToWatch: .purple
        }
    }
}

/// Settings → Tracking's "Update trackers after watching".
struct MediaTrackUpdatePicker: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var tracking = app.mediaTracking
        Picker("Update trackers after watching", selection: $tracking.updateMode) {
            ForEach(MediaTrackUpdateMode.allCases) { Text($0.title).tag($0) }
        }
        .accessibilityIdentifier("media-track-update-mode")
    }
}
