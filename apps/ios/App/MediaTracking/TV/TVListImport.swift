import Foundation
import MangaData
import Observation
import SwiftUI

/// "Track your library" › Movies & TV: Trakt's watched shows and watchlist, Simkl's Watching and Plan to watch,
/// each added as a Stremio item (`series/tt…` / `movie/tt…`, keyed by its IMDb id) and linked to the tracker entry;
/// the tracker pull then fills in the progress. Entries without an IMDb id are skipped.
@MainActor
@Observable
final class TVListImporter {
    private(set) var running = false
    private(set) var added = 0
    private(set) var alreadyThere = 0
    private(set) var skipped = 0
    private(set) var finished = false
    private(set) var error: String?

    /// One entry to import, from either tracker.
    struct Item: Equatable {
        var tracker: TrackerID
        var remoteID: Int64
        var kind: MediaKind
        var title: String
        var imdbID: String
        var status: AnimeStatus
    }

    func start(_ tracker: TrackerID, app: AppModel) {
        guard !running else { return }
        running = true
        finished = false
        error = nil
        added = 0
        alreadyThere = 0
        skipped = 0
        Task {
            defer {
                running = false
                finished = true
            }
            do {
                let items = try await Self.items(tracker, tv: app.tvTracking)
                skipped = items.skipped
                var mediaIDs: [Int64] = []
                for item in items.found {
                    if let result = await Self.add(item, app: app) {
                        mediaIDs.append(result.mediaID)
                        if result.existed {
                            alreadyThere += 1
                        } else {
                            added += 1
                        }
                    }
                }
                MediaModeStore.shared.libraryChanged()
                for mediaID in mediaIDs {
                    await app.mediaTracking.pull(mediaID: mediaID, interactive: false, force: true)
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    static func items(_ tracker: TrackerID, tv: TVTracking) async throws -> (found: [Item], skipped: Int) {
        var found: [Item] = []
        var skipped = 0
        if tracker == .trakt {
            for (item, status) in try await tv.trakt.importList() {
                guard let imdb = item.ids["imdb"], imdb.hasPrefix("tt") else {
                    skipped += 1
                    continue
                }
                found.append(Item(
                    tracker: .trakt, remoteID: item.traktID, kind: item.kind, title: item.title, imdbID: imdb,
                    status: status
                ))
            }
        } else {
            for item in try await tv.simkl.importList() {
                guard let imdb = item.ids["imdb"], imdb.hasPrefix("tt") else {
                    skipped += 1
                    continue
                }
                found.append(Item(
                    tracker: .simkl, remoteID: item.simklID, kind: item.kind, title: item.title, imdbID: imdb,
                    status: item.status
                ))
            }
        }
        return (found, skipped)
    }

    /// The Stremio url of an item (`series/tt…` / `movie/tt…`).
    nonisolated static func stremioURL(kind: MediaKind, imdbID: String) -> String {
        "\(kind == .movie ? "movie" : "series")/\(imdbID)"
    }

    /// Adds and links one entry; returns its media id and whether it was in the library already.
    static func add(_ item: Item, app: AppModel) async -> (mediaID: Int64, existed: Bool)? {
        let database = app.database
        var record = MediaRecord(
            kind: item.kind,
            sourceID: MediaRecord.stremioSourceID,
            url: Self.stremioURL(kind: item.kind, imdbID: item.imdbID),
            title: item.title
        )
        record.initialized = false
        guard let stored = try? await database.networkToLocalMedia(record), let mediaID = stored.id else { return nil }
        let existed = stored.favorite
        if !existed {
            try? await database.setMediaFavorite(mediaID: mediaID, true)
        }
        let provider = item.tracker == .trakt ? "trakt" : "simkl"
        try? await database.setExternalIDs(mediaID: mediaID, ["imdb": item.imdbID, provider: String(item.remoteID)])
        let existing = await (try? database.mediaTracks(mediaID: mediaID)) ?? []
        guard !existing.contains(where: { $0.trackerID == item.tracker.rawValue }) else { return (mediaID, existed) }
        var track = MediaTrackRecord(mediaID: mediaID, trackerID: item.tracker.rawValue, remoteID: item.remoteID)
        track.title = item.title
        track.status = item.status.stored(for: item.tracker)
        track.totalEpisodes = item.kind == .movie ? 1 : 0
        track.remoteURL = item.tracker == .trakt
            ? TraktRequests.webURL(kind: item.kind, slug: String(item.remoteID))
            : SimklRequests.webURL(kind: item.kind, simklID: item.remoteID)
        _ = try? await database.saveMediaTrack(track)
        app.mediaTracking.markSynced(mediaID: mediaID, trackerID: item.tracker.rawValue)
        return (mediaID, existed)
    }
}

/// The Movies & TV half of "Track your library".
struct TVListImportSections: View {
    @Environment(AppModel.self) private var app
    @State private var importer = TVListImporter()
    @State private var tracker: TrackerID?

    private var trackers: [TrackerID] {
        TrackerID.tvTrackers.filter(app.tracking.isLoggedIn)
    }

    var body: some View {
        if trackers.isEmpty {
            Section {
                Text("Log in to Trakt or Simkl in Settings → Tracking to import your movies and shows.")
                    .foregroundStyle(.secondary)
            }
            .themedRows()
        } else {
            Section {
                Picker("Import from", selection: Binding { tracker ?? trackers[0] } set: { tracker = $0 }) {
                    ForEach(trackers) { Text($0.name).tag($0) }
                }
                if importer.running {
                    HStack {
                        ProgressView()
                        Text("Importing…").foregroundStyle(.secondary)
                    }
                } else {
                    Button("Import movies & shows", systemImage: "square.and.arrow.down") {
                        importer.start(tracker ?? trackers[0], app: app)
                    }
                    .accessibilityIdentifier("tv-import-start")
                }
            } footer: {
                Text("Trakt's watched shows and watchlist, or Simkl's Watching and Plan to watch, go into your "
                    + "library as Stremio items and stay linked; progress follows from the tracker.")
            }
            .themedRows()
            if let error = importer.error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.footnote)
                }
                .themedRows()
            }
            if importer.finished, importer.error == nil {
                Section {
                    LabeledContent("Added", value: "\(importer.added)")
                    LabeledContent("Already in your library", value: "\(importer.alreadyThere)")
                    if importer.skipped > 0 {
                        LabeledContent("Without an IMDb id (skipped)", value: "\(importer.skipped)")
                    }
                } header: {
                    Text("Done")
                }
                .themedRows()
            }
        }
    }
}
