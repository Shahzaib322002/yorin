import MangaData
import SwiftUI

/// J2K's tracking sheet for one manga: each tracker's entry (status, chapters, score, dates),
/// or a button to find and link it. Only trackers that work are listed.
struct TrackingSheet: View {
    let manga: MangaRecord

    @Environment(AppModel.self) private var app
    @State private var tracks: [TrackRecord] = []
    @State private var searchingFor: TrackerID?
    @State private var error: String?
    /// The trackers' progress when it's ahead of the read chapters here and syncing is manual.
    @State private var behind: (progress: Double, count: Int)?
    @State private var syncedMessage: String?

    var body: some View {
        NavigationStack {
            List {
                syncSection
                ForEach(TrackerID.mangaTrackers.filter(\.isAvailable)) { tracker in
                    Section {
                        if app.tracking.expiredLogins.contains(tracker) {
                            Label("Login expired. Log in again from Settings → Tracking", systemImage: "key.slash")
                                .foregroundStyle(.orange)
                        } else if !app.tracking.isLoggedIn(tracker) {
                            Text("Log in from Settings → Tracking").foregroundStyle(.secondary)
                        } else if let track = tracks.first(where: { $0.syncID == tracker.rawValue }) {
                            TrackEditor(tracker: tracker, track: track) { updated in
                                Task { await save(updated) }
                            } remove: { fromTracker in
                                Task { await remove(track, fromTracker: fromTracker) }
                            }
                        } else {
                            Button("Add tracking", systemImage: "plus") { searchingFor = tracker }
                        }
                    } header: {
                        HStack(spacing: 8) {
                            TrackerLogo(tracker: tracker, size: 22).accessibilityHidden(true)
                            Text(tracker.name)
                        }
                        .accessibilityAddTraits(.isHeader)
                    }
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.footnote)
                }
            }
            .navigationTitle("Tracking")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $searchingFor) { tracker in
                TrackSearchView(tracker: tracker, initialQuery: manga.title) { media in
                    searchingFor = nil
                    Task { await bind(media) }
                }
            }
            .task { await reload() }
        }
    }

    @ViewBuilder
    private var syncSection: some View {
        if let behind {
            Section {
                Button(
                    "Mark chapters up to \(Self.chapterLabel(behind.progress)) as read",
                    systemImage: "checkmark.circle"
                ) {
                    Task { await syncRead() }
                }
            } footer: {
                Text("Your tracker is \(Self.chapterCount(behind.count)) ahead of what's read here.")
            }
        } else if let syncedMessage {
            Section {
                Label(syncedMessage, systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
            }
        }
    }

    private func reload() async {
        let mangaID = manga.id ?? 0
        tracks = await (try? app.database.tracks(mangaID: mangaID)) ?? []
        // J2K refreshes linked entries from the tracker when the sheet opens.
        guard !tracks.isEmpty else { return }
        let report = await app.tracking.refresh(mangaID: mangaID, app: app, force: true)
        tracks = await (try? app.database.tracks(mangaID: mangaID)) ?? []
        if let report, !report.failed.isEmpty, error == nil {
            error = "Couldn't refresh from \(report.failed.map(\.name).sorted().joined(separator: ", "))."
        }
        await checkReadBehind()
    }

    /// Aidoku's history sync: marks chapters read up to the trackers' progress, by the Ask /
    /// Always / Never option. The sheet is opened on purpose, so a dismissed prompt shows again.
    private func checkReadBehind() async {
        let mangaID = manga.id ?? 0
        let chapters = await (try? app.database.chapters(mangaID: mangaID)) ?? []
        switch TrackerReadDecision.decide(
            mode: app.tracking.options.readSyncMode,
            chapters: chapters,
            tracks: tracks,
            dismissedProgress: nil,
            interactive: true
        ) {
        case .nothing:
            behind = nil
        case .markRead:
            await syncRead()
        case let .ask(progress, count):
            behind = (progress, count)
        }
    }

    private func syncRead() async {
        let progress = behind?.progress ?? tracks.map(\.lastChapterRead).max() ?? 0
        let count = await app.tracking.syncReadFromTrackers(mangaID: manga.id ?? 0, app: app)
        behind = nil
        if count > 0 {
            Haptics.play(.success)
            syncedMessage = "Marked \(Self.chapterCount(count)) up to \(Self.chapterLabel(progress)) as read"
        }
    }

    private static func chapterCount(_ count: Int) -> String {
        count == 1 ? "1 chapter" : "\(count) chapters"
    }

    private static func chapterLabel(_ chapter: Double) -> String {
        chapter.rounded() == chapter ? String(Int(chapter)) : String(chapter)
    }

    private func bind(_ media: TrackerMedia) async {
        do {
            _ = try await app.tracking.bind(media, mangaID: manga.id ?? 0, app: app)
            Haptics.play(.success)
            error = nil
        } catch {
            Haptics.play(.failure)
            self.error = error.localizedDescription
        }
        await reload()
    }

    private func save(_ track: TrackRecord) async {
        do {
            _ = try await app.tracking.update(track, app: app)
            error = nil
        } catch {
            // Only failures: every stepper tap saves, and a tap per save would be noisy.
            Haptics.play(.failure)
            self.error = error.localizedDescription
        }
        await reload()
    }

    private func remove(_ track: TrackRecord, fromTracker: Bool) async {
        do {
            try await app.tracking.remove(track, fromTracker: fromTracker, app: app)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        await reload()
    }
}

/// One tracker entry: title (opens the tracker), status, chapters, score, start and finish dates.
private struct TrackEditor: View {
    let tracker: TrackerID
    let track: TrackRecord
    let save: (TrackRecord) -> Void
    let remove: (Bool) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var confirmingRemoval = false

    var body: some View {
        let scores = app.tracking.scoreChoices(for: tracker)
        Button {
            if let url = URL(string: track.trackingURL) {
                openURL(url)
            }
        } label: {
            Label(track.title, systemImage: "arrow.up.right.square")
        }
        .accessibilityHint("Opens the entry on \(tracker.name)")
        Picker("Status", selection: binding(\.status)) {
            ForEach(tracker.statuses, id: \.value) { Text($0.title).tag($0.value) }
        }
        Stepper(
            "Chapters \(Int(track.lastChapterRead))\(track.totalChapters > 0 ? " / \(track.totalChapters)" : "")",
            value: binding(\.lastChapterRead),
            in: 0 ... Double(track.totalChapters > 0 ? track.totalChapters : 100_000)
        )
        Picker("Score", selection: Binding(
            get: { app.tracking.scoreIndex(track.score, tracker: tracker) },
            set: { index in
                var updated = track
                updated.score = app.tracking.score(forIndex: index, tracker: tracker)
                save(updated)
            }
        )) {
            ForEach(scores.indices, id: \.self) { Text(scores[$0]).tag($0) }
        }
        dateRow("Started", \.startDate)
        dateRow("Finished", \.finishDate)
        Button("Remove", role: .destructive) { confirmingRemoval = true }
            .confirmationDialog("Remove tracking?", isPresented: $confirmingRemoval) {
                Button("Remove here only") { remove(false) }
                Button("Also remove from \(tracker.name)", role: .destructive) { remove(true) }
            }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<TrackRecord, Value>) -> Binding<Value> {
        Binding(get: { track[keyPath: keyPath] }, set: { value in
            var updated = track
            updated[keyPath: keyPath] = value
            save(updated)
        })
    }

    @ViewBuilder
    private func dateRow(_ title: String, _ keyPath: WritableKeyPath<TrackRecord, Millis>) -> some View {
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

/// Searches a tracker to link a manga, as J2K's tracker search.
private struct TrackSearchView: View {
    let tracker: TrackerID
    let initialQuery: String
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
                            Text([media.format, media.status, media.chapters.map { "\($0) chapters" }]
                                .compactMap(\.self).joined(separator: " · "))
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
            .onSubmit(of: .search) { Task { await search() } }
            .navigationTitle("Search \(tracker.name)")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                query = initialQuery
                await search()
            }
        }
    }

    private func search() async {
        loading = true
        defer { loading = false }
        do {
            results = try await app.tracking.search(query, on: tracker)
            error = results.isEmpty ? "No results" : nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
