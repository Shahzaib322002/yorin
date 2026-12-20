import MangaData
import SwiftUI

/// The tracking sheet of a novel, as the media one: a section per tracker (AniList, MyAnimeList, Hardcover) with the
/// linked
/// entry (status, chapters read, score, dates) or a button to find and link it. With none logged in it links to the
/// tracking settings.
struct NovelTrackingSheet: View {
    let novelID: Int64
    let title: String
    /// A book lists Hardcover first, any other novel AniList first.
    var kind: NovelKind = .web

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var tracks: [NovelTrackRecord] = []
    @State private var searchingFor: TrackerID?
    @State private var error: String?

    private var manager: NovelTrackingManager {
        app.novelTracking
    }

    /// The trackers of the sheet: the three with accounts always, a novel site only when logged in or linked (it
    /// is logged in under Settings › Tracking › Novel sites).
    private var trackers: [TrackerID] {
        NovelTrackingManager.trackers(for: kind).filter { tracker in
            !TrackerID.novelSiteTrackers.contains(tracker) || app.tracking.isLoggedIn(tracker)
                || tracks.contains { $0.trackerID == tracker.rawValue }
        }
    }

    private var accountTrackers: [TrackerID] {
        trackers.filter { !TrackerID.novelSiteTrackers.contains($0) }
    }

    private var anyLoggedIn: Bool {
        trackers.contains {
            app.tracking.isLoggedIn($0) || app.tracking.expiredLogins.contains($0)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if anyLoggedIn {
                    ForEach(trackers) { tracker in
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
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(Color.novelsError)
                        .font(.footnote)
                }
            }
            .navigationTitle("Tracking")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $searchingFor) { tracker in
                NovelTrackSearchView(tracker: tracker, initialQuery: title) { media in
                    searchingFor = nil
                    Task { await bind(media) }
                }
            }
            .task(id: manager.revision) { tracks = await manager.tracks(novelID: novelID) }
        }
    }

    private var logInSection: some View {
        Section {
            HStack(spacing: 12) {
                HStack(spacing: -6) {
                    ForEach(accountTrackers) { TrackerLogo(tracker: $0, size: 28) }
                }
                Text("Log in to AniList, MyAnimeList or Hardcover to track this novel.").font(.subheadline)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            NavigationLink {
                TrackingSettingsView(showsLibraryTracking: false)
            } label: {
                Label("Open tracking settings", systemImage: "gearshape")
            }
        } footer: {
            Text("Novels track on AniList and MyAnimeList, books on Hardcover. "
                + "Chapters you finish are sent forward only.")
        }
    }

    @ViewBuilder
    private func content(_ tracker: TrackerID) -> some View {
        if app.tracking.expiredLogins.contains(tracker) {
            Label("Login expired. Log in again from Settings → Tracking", systemImage: "key.slash")
                .foregroundStyle(.orange)
        } else if !app.tracking.isLoggedIn(tracker) {
            Text("Log in from Settings → Tracking").foregroundStyle(Color.novelsMuted)
        } else if let track = tracks.first(where: { $0.trackerID == tracker.rawValue }) {
            if let failure = manager.failure(novelID: novelID, trackerID: track.trackerID) {
                VStack(alignment: .leading, spacing: 4) {
                    Label(failure, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.novelsError)
                        .font(.footnote)
                    Button("Retry") { Task { await manager.push(track) } }
                }
            }
            NovelTrackEditor(tracker: tracker, track: track) { updated in
                Task { await manager.update(updated) }
            } remove: { fromTracker in
                Task { await remove(track, fromTracker: fromTracker) }
            }
        } else {
            Button("Add tracking", systemImage: "plus") { searchingFor = tracker }
        }
    }

    private func bind(_ media: TrackerMedia) async {
        do {
            try await manager.bind(media, novelID: novelID)
            Haptics.play(.success)
            error = nil
        } catch {
            Haptics.play(.failure)
            self.error = error.localizedDescription
        }
    }

    private func remove(_ track: NovelTrackRecord, fromTracker: Bool) async {
        do {
            try await manager.remove(track, fromTracker: fromTracker)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// One entry: title (opens the tracker), status, chapters read, score, start and finish dates.
private struct NovelTrackEditor: View {
    let tracker: TrackerID
    let track: NovelTrackRecord
    let save: (NovelTrackRecord) -> Void
    let remove: (Bool) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var confirmingRemoval = false

    private var status: NovelTrackRules.Status {
        NovelTrackRules.Status(rawValue: track.status) ?? .reading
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
            get: { status },
            set: { save(NovelTrackRules.withStatus(track, $0, now: .now)) }
        )) {
            ForEach(NovelTrackingManager.statuses(for: tracker), id: \.self) { Text(Self.title($0)).tag($0) }
        }
        Stepper(
            "Chapters \(Int(track.lastChapterRead))\(track.totalChapters > 0 ? " / \(track.totalChapters)" : "")",
            value: Binding(
                get: { Int(track.lastChapterRead) },
                set: { save(NovelTrackRules.withProgress(track, chapter: $0, now: .now)) }
            ),
            in: 0 ... (track.totalChapters > 0 ? track.totalChapters : 100_000)
        )
        if tracker != .novelUpdates {
            scorePicker(scores)
        }
        dateRow("Started", \.startDate)
        dateRow("Finished", \.finishDate)
        Button("Remove", role: .destructive) { confirmingRemoval = true }
            .confirmationDialog("Remove tracking?", isPresented: $confirmingRemoval) {
                Button("Remove here only") { remove(false) }
                Button("Also remove from \(tracker.name)", role: .destructive) { remove(true) }
            }
    }

    private func scorePicker(_ scores: [String]) -> some View {
        Picker("Score", selection: Binding(
            get: {
                app.tracking.scoreIndex(MediaTrackRules.scaleUnits(track.score, tracker: tracker), tracker: tracker)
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
    }

    static let order: [NovelTrackRules.Status] = [.reading, .planToRead, .completed, .rereading, .onHold, .dropped]

    static func title(_ status: NovelTrackRules.Status) -> String {
        AnimeStatus(rawValue: status.rawValue)?.novelTitle ?? "Reading"
    }

    @ViewBuilder
    private func dateRow(_ title: String, _ keyPath: WritableKeyPath<NovelTrackRecord, Millis>) -> some View {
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

/// Searches a tracker to link the novel.
struct NovelTrackSearchView: View {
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
                            Text([
                                media.format,
                                media.status,
                                media.year.map(String.init),
                                media.chapters.map { "\($0) chapters" },
                            ].compactMap(\.self).joined(separator: " · "))
                                .font(.caption).foregroundStyle(Color.novelsMuted)
                        }
                    }
                }
            }
            .overlay {
                if loading {
                    ProgressView()
                } else if let error {
                    Text(error).foregroundStyle(Color.novelsMuted)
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
            results = try await app.novelTracking.search(query, on: tracker)
            error = results.isEmpty ? "No results" : nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
