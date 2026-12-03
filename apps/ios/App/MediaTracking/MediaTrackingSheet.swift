import MangaData
import SwiftUI

/// The media tracking sheet, as the manga one: a section per tracker of the title's kind (`TrackerScope`: anime on
/// AniList, MyAnimeList and Kitsu; movies and shows on Trakt and Simkl) with its entry (status, progress, score,
/// dates) or a button to find and link it. With none of them logged in it says which to log in to and links to the
/// tracking settings.
struct MediaTrackingSheet: View {
    let mediaID: Int64
    let title: String
    let kind: MediaKind

    @Environment(AppModel.self) private var app
    @State private var tracks: [MediaTrackRecord] = []
    @State private var searchingFor: TrackerID?
    @State private var error: String?

    init(mediaID: Int64, title: String, kind: MediaKind) {
        self.mediaID = mediaID
        self.title = title
        self.kind = kind
    }

    private var tracking: MediaTrackingManager {
        app.mediaTracking
    }

    private var scope: [TrackerID] {
        TrackerScope.trackers(for: kind)
    }

    private var anyLoggedIn: Bool {
        scope.contains { app.tracking.isLoggedIn($0) || app.tracking.expiredLogins.contains($0) }
    }

    var body: some View {
        NavigationStack {
            List {
                if anyLoggedIn {
                    ForEach(scope) { tracker in
                        Section {
                            content(tracker)
                        } header: {
                            HStack(spacing: 8) {
                                TrackerLogo(tracker: tracker, size: 22)
                                Text(tracker.name)
                            }
                            .accessibilityAddTraits(.isHeader)
                        }
                    }
                } else {
                    logInSection
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.footnote)
                }
            }
            .navigationTitle("Tracking")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $searchingFor) { tracker in
                MediaTrackSearchView(tracker: tracker, initialQuery: title, mediaID: mediaID) { media in
                    searchingFor = nil
                    Task { await bind(media) }
                }
            }
            .task(id: tracking.revision) { tracks = await tracking.tracks(mediaID: mediaID) }
            .task { await tracking.pull(mediaID: mediaID, interactive: true, force: true) }
        }
    }

    /// No tracker of the kind logged in: "Log in to Trakt / Simkl to track this title".
    private var logInSection: some View {
        Section {
            HStack(spacing: 12) {
                HStack(spacing: -6) {
                    ForEach(scope) { TrackerLogo(tracker: $0, size: 28) }
                }
                Text(TrackerScope.logInLine(kind)).font(.subheadline)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            NavigationLink {
                TrackingSettingsView(showsLibraryTracking: false)
            } label: {
                Label("Open tracking settings", systemImage: "gearshape")
            }
            .accessibilityIdentifier("media-track-open-settings")
        } footer: {
            Text(TrackerScope.tracksWithLine(kind))
        }
    }

    @ViewBuilder
    private func content(_ tracker: TrackerID) -> some View {
        if app.tracking.expiredLogins.contains(tracker) {
            Label("Login expired. Log in again from Settings → Tracking", systemImage: "key.slash")
                .foregroundStyle(.orange)
        } else if !app.tracking.isLoggedIn(tracker) {
            Text("Log in from Settings → Tracking").foregroundStyle(.secondary)
        } else if let track = tracks.first(where: { $0.trackerID == tracker.rawValue }) {
            syncRow(track)
            MediaTrackEditor(tracker: tracker, track: track, kind: kind) { updated in
                Task { await tracking.update(updated) }
            } remove: { fromTracker in
                Task { await remove(track, fromTracker: fromTracker) }
            }
        } else {
            Button("Add tracking", systemImage: "plus") { searchingFor = tracker }
        }
    }

    @ViewBuilder
    private func syncRow(_ track: MediaTrackRecord) -> some View {
        switch tracking.state(mediaID: mediaID, trackerID: track.trackerID) {
        case .synced:
            EmptyView()
        case .syncing:
            Label("Syncing…", systemImage: "arrow.triangle.2.circlepath").foregroundStyle(.secondary)
        case .queued:
            Button("Waiting to sync · Retry now", systemImage: "clock") {
                Task { await tracking.retry(mediaID: mediaID, trackerID: track.trackerID) }
            }
            .foregroundStyle(.orange)
        case let .failed(message, needsLogin):
            VStack(alignment: .leading, spacing: 4) {
                Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.footnote)
                if !needsLogin {
                    Button("Retry") { Task { await tracking.retry(mediaID: mediaID, trackerID: track.trackerID) } }
                }
            }
        }
    }

    private func bind(_ media: TrackerMedia) async {
        do {
            try await tracking.bind(media, mediaID: mediaID)
            Haptics.play(.success)
            error = nil
        } catch {
            Haptics.play(.failure)
            self.error = error.localizedDescription
        }
    }

    private func remove(_ track: MediaTrackRecord, fromTracker: Bool) async {
        do {
            try await tracking.remove(track, fromTracker: fromTracker)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// One entry: title (opens the tracker), status, progress (episodes; a season and episode for TV; Watched / Not
/// watched for a movie), score, start and finish dates (not for Trakt and Simkl, which keep none).
private struct MediaTrackEditor: View {
    let tracker: TrackerID
    let track: MediaTrackRecord
    let kind: MediaKind
    let save: (MediaTrackRecord) -> Void
    let remove: (Bool) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var confirmingRemoval = false

    private var isTV: Bool {
        TrackerID.tvTrackers.contains(tracker)
    }

    var body: some View {
        let scores = app.tracking.scoreChoices(for: tracker)
        Button {
            if let url = URL(string: track.remoteURL) {
                openURL(url)
            }
        } label: {
            Label(track.title.isEmpty ? tracker.name : track.title, systemImage: "arrow.up.right.square")
        }
        .accessibilityHint("Opens the entry on \(tracker.name)")
        Picker("Status", selection: Binding(
            get: { track.animeStatus },
            set: { status in
                var updated = track
                updated.status = status.stored(for: tracker)
                save(updated)
            }
        )) {
            ForEach(AnimeStatus.ordered) { Text($0.title(for: tracker)).tag($0) }
        }
        progressRows
        Picker("Score", selection: Binding(
            get: { app.tracking.scoreIndex(MediaTrackRules.scaleUnits(track.score, tracker: tracker), tracker: tracker)
            },
            set: { index in
                var updated = track
                updated.score = MediaTrackRules.storedUnits(
                    app.tracking.score(forIndex: index, tracker: tracker), tracker: tracker
                )
                save(updated)
            }
        )) {
            ForEach(scores.indices, id: \.self) { Text(scores[$0]).tag($0) }
        }
        if !isTV {
            dateRow("Started", \.startDate)
            dateRow("Finished", \.finishDate)
        }
        Button("Remove", role: .destructive) { confirmingRemoval = true }
            .confirmationDialog("Remove tracking?", isPresented: $confirmingRemoval) {
                Button("Remove here only") { remove(false) }
                Button("Also remove from \(tracker.name)", role: .destructive) { remove(true) }
            }
    }

    @ViewBuilder
    private var progressRows: some View {
        switch kind {
        case .movie:
            Toggle("Watched", isOn: Binding(
                get: { track.lastEpisodeSeen >= 1 },
                set: { save(TVTrackRules.movieToggled(track, watched: $0, now: .now)) }
            ))
            .accessibilityValue(track.lastEpisodeSeen >= 1 ? "Watched" : "Not watched")
        case .tv:
            let code = track.progress
            Stepper {
                Text("Episode \(TVEpisodeCode.label(code) ?? "–")")
            } onIncrement: {
                saveProgress(TVTrackRules.stepped(code, by: 1))
            } onDecrement: {
                saveProgress(TVTrackRules.stepped(code, by: -1))
            }
        case .anime, .other:
            Stepper(
                "Episodes \(track.progress)\(track.totalEpisodes > 0 ? " / \(track.totalEpisodes)" : "")",
                value: Binding(get: { track.lastEpisodeSeen }, set: { saveProgress(Int($0)) }),
                in: 0 ... Double(track.totalEpisodes > 0 ? track.totalEpisodes : 10000)
            )
        }
    }

    private func saveProgress(_ value: Int) {
        var updated = track
        updated.lastEpisodeSeen = Double(value)
        save(updated)
    }

    @ViewBuilder
    private func dateRow(_ title: String, _ keyPath: WritableKeyPath<MediaTrackRecord, Millis>) -> some View {
        let millis = track[keyPath: keyPath]
        if millis > 0 {
            DatePicker(title, selection: Binding(
                get: { Date(timeIntervalSince1970: Double(millis) / 1000) },
                set: { date in
                    var updated = track
                    updated[keyPath: keyPath] = Millis(date.timeIntervalSince1970 * 1000)
                    save(updated)
                }
            ), displayedComponents: .date)
        } else {
            Button("Set \(title.lowercased()) date") {
                var updated = track
                updated[keyPath: keyPath] = .now
                save(updated)
            }
        }
    }
}

/// Searches a tracker to link the title. Trakt and Simkl first look the title up by its IMDb id, and show only
/// results of the title's kind.
struct MediaTrackSearchView: View {
    let tracker: TrackerID
    let initialQuery: String
    let mediaID: Int64
    let pick: (TrackerMedia) -> Void

    @Environment(AppModel.self) private var app
    @State private var query = ""
    @State private var results: [TrackerMedia] = []
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List(results) { media in
                Button { pick(media) } label: {
                    HStack(alignment: .top, spacing: 12) {
                        CoverImage(url: media.cover, cornerRadius: 4).frame(width: 52)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(media.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                            Text([
                                media.format,
                                media.status,
                                media.year.map(String.init),
                                media.chapters.map { "\($0) episodes" },
                            ].compactMap(\.self).joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .overlay {
                if loading {
                    ProgressView()
                } else if let error {
                    Text(error).foregroundStyle(.secondary)
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .onSubmit(of: .search) { Task { await search(lookUp: false) } }
            .navigationTitle("Search \(tracker.name)")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                query = initialQuery
                await search(lookUp: true)
            }
        }
    }

    private func search(lookUp: Bool) async {
        loading = true
        defer { loading = false }
        do {
            results = try await app.mediaTracking.search(query, tracker: tracker, mediaID: mediaID, lookUp: lookUp)
            error = results.isEmpty ? "No results" : nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
