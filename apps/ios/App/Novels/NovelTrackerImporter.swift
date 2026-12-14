import Foundation
import MangaData
import MediaCore
import NovelCore
import Observation
import SwiftUI

/// Import from trackers, for novel lists (AniList format NOVEL, MyAnimeList light novels and novels, and Hardcover's
/// shelves except Ignored). A novel already in the library is only linked to the entry. Any other is added as a
/// `novel/tracker` light novel (url `anilist:<id>` or `mal:<id>`), or a book for Hardcover (url `hardcover:<id>`),
/// in the category named after its status; "Find in sources" on its page matches it to
/// a plugin later. Nothing is removed.
@MainActor
@Observable
final class NovelTrackerImporter {
    enum Phase: Equatable {
        case idle
        case running(done: Int, total: Int)
        case finished
    }

    private(set) var phase: Phase = .idle
    private(set) var added = 0
    private(set) var linked = 0
    private(set) var errors: [String] = []

    /// One title across trackers.
    private struct Item {
        var entries: [TrackerID: RemoteAnimeEntry] = [:]

        var main: RemoteAnimeEntry {
            entries[.aniList] ?? entries.values.first!
        }
    }

    func run(app: AppModel) async {
        added = 0
        linked = 0
        errors = []
        phase = .running(done: 0, total: 0)
        var lists: [TrackerID: [RemoteAnimeEntry]] = [:]
        for tracker in NovelTrackingManager.trackers where app.tracking.isLoggedIn(tracker) {
            do {
                lists[tracker] = try await app.novelTracking.list(on: tracker)
            } catch {
                errors.append("\(tracker.name): \(error.localizedDescription)")
            }
        }
        let items = Self.merge(lists)
        phase = .running(done: 0, total: items.count)
        let database = app.database
        var library = await (try? database.novelLibrary()) ?? []
        var categories: [String: Int64] = [:]
        for (index, item) in items.enumerated() {
            do {
                if let match = await findMatch(item, in: library, database: database) {
                    try await bind(item, to: match, database: database)
                    linked += 1
                } else if let created = try await add(item, categories: &categories, database: database) {
                    library.append(created)
                    added += 1
                }
            } catch {
                errors.append("\(item.main.title): \(error.localizedDescription)")
            }
            phase = .running(done: index + 1, total: items.count)
        }
        MediaModeStore.shared.libraryChanged()
        app.novelTracking.bump()
        phase = .finished
    }

    // MARK: Matching

    /// AniList entries first; a MyAnimeList entry joins one that has its id (`idMal`) or a matching title.
    private static func merge(_ lists: [TrackerID: [RemoteAnimeEntry]]) -> [Item] {
        var items: [Item] = (lists[.aniList] ?? []).map { Item(entries: [.aniList: $0]) }
        for entry in lists[.myAnimeList] ?? [] {
            if let index = items.firstIndex(where: { item in
                item.entries[.myAnimeList] == nil
                    && (item.main.malID == entry.remoteID || TrackerImport.matchesLibraryTitle(
                        trackerEntry(item.main), title: entry.title, altTitles: entry.altTitles
                    ))
            }) {
                items[index].entries[.myAnimeList] = entry
            } else {
                items.append(Item(entries: [.myAnimeList: entry]))
            }
        }
        // Hardcover's books are their own catalogue: one item each.
        items += (lists[.hardcover] ?? []).map { Item(entries: [.hardcover: $0]) }
        return items
    }

    private static func trackerEntry(_ entry: RemoteAnimeEntry) -> TrackerImport.Entry {
        TrackerImport.Entry(
            tracker: entry.tracker.rawValue, kind: .manga, remoteID: entry.remoteID, title: entry.title,
            altTitles: entry.altTitles, status: status(entry.status), progress: entry.progress, year: entry.year
        )
    }

    private static func status(_ status: AnimeStatus) -> TrackerImport.Status {
        switch status {
        case .watching, .rewatching: .current
        case .planToWatch: .planning
        case .completed: .completed
        case .onHold: .paused
        case .dropped: .dropped
        }
    }

    private static func externalIDs(_ item: Item) -> [String: String] {
        var ids: [String: String] = [:]
        if let entry = item.entries[.aniList] {
            ids["anilist"] = String(entry.remoteID)
            if let mal = entry.malID {
                ids["mal"] = String(mal)
            }
        }
        if let entry = item.entries[.myAnimeList] {
            ids["mal"] = String(entry.remoteID)
        }
        if let entry = item.entries[.hardcover] {
            ids["hardcover"] = String(entry.remoteID)
        }
        return ids
    }

    private static func trackerURLs(_ item: Item) -> [String] {
        [(TrackerID.aniList, "anilist"), (.myAnimeList, "mal"), (.hardcover, "hardcover")]
            .compactMap { tracker, prefix in
                item.entries[tracker].map { "\(prefix):\($0.remoteID)" }
            }
    }

    private func findMatch(_ item: Item, in library: [LibraryNovel], database: AppDatabase) async -> LibraryNovel? {
        let ids = Self.externalIDs(item)
        let urls = Self.trackerURLs(item)
        let entry = Self.trackerEntry(item.main)
        for candidate in library {
            guard let id = candidate.novel.id else { continue }
            if candidate.novel.sourceID == NovelIDs.trackerSourceID, urls.contains(candidate.novel.url) {
                return candidate
            }
            let tracks = await (try? database.novelTracks(novelID: id)) ?? []
            if tracks.contains(where: { track in
                TrackerID(rawValue: track.trackerID).flatMap { item.entries[$0] }?.remoteID == track.remoteID
            }) {
                return candidate
            }
            let known = await (try? database.novelExternalIDs(novelID: id)) ?? [:]
            if ids.contains(where: { known[$0.key] == $0.value }) {
                return candidate
            }
        }
        return library.first {
            TrackerImport.matchesLibraryTitle(entry, title: $0.novel.title)
        }
    }

    // MARK: Writing

    private func bind(_ item: Item, to match: LibraryNovel, database: AppDatabase) async throws {
        guard let novelID = match.novel.id else { return }
        try await bind(item, novelID: novelID, database: database)
    }

    private func bind(_ item: Item, novelID: Int64, database: AppDatabase) async throws {
        let bound = try await Set(database.novelTracks(novelID: novelID).map(\.trackerID))
        for (tracker, entry) in item.entries where !bound.contains(tracker.rawValue) {
            try await database.saveNovelTrack(NovelTrackingManager.record(entry, novelID: novelID, tracker: tracker))
        }
        let known = await (try? database.novelExternalIDs(novelID: novelID)) ?? [:]
        let merged = known.merging(Self.externalIDs(item)) { mine, _ in mine }
        try await database.setNovelExternalIDs(novelID: novelID, merged)
    }

    private func add(
        _ item: Item,
        categories: inout [String: Int64],
        database: AppDatabase
    ) async throws -> LibraryNovel? {
        guard let url = Self.trackerURLs(item).first else { return nil }
        let kind: NovelKind = item.entries.keys.contains(.hardcover) ? .book : .light
        var record = NovelRecord(kind: kind, sourceID: NovelIDs.trackerSourceID, url: url, title: item.main.title)
        record.coverURL = (item.entries.values.compactMap(\.cover)).first
        let stored = try await database.networkToLocalNovel(record)
        guard let novelID = stored.id else { return nil }
        let name = Self.status(item.main.status).category(for: .manga)
        let categoryID: Int64 = if let known = categories[name] {
            known
        } else if let existing = try await database.novelCategories().first(where: { $0.name == name })?.id {
            existing
        } else {
            try await database.createNovelCategory(named: name).id ?? 0
        }
        categories[name] = categoryID
        try await database.setNovelFavorite(novelID: novelID, true, categories: [categoryID])
        try await bind(item, novelID: novelID, database: database)
        return try await database.novelLibrary().first { $0.novel.id == novelID }
    }
}

/// Settings entry in the novel library menu: runs the import and shows the outcome.
struct NovelTrackerImportSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var importer = NovelTrackerImporter()

    private var loggedIn: [TrackerID] {
        NovelTrackingManager.trackers.filter { app.tracking.isLoggedIn($0) }
    }

    var body: some View {
        NavigationStack {
            Form {
                switch importer.phase {
                case .idle:
                    Section {
                        if loggedIn.isEmpty {
                            Text("Log in to AniList, MyAnimeList or Hardcover in Settings → Tracking first.")
                                .foregroundStyle(Color.novelsMuted)
                        } else {
                            Text("Adds the novels on your \(loggedIn.map(\.name).joined(separator: " and ")) lists to "
                                + "the library, in a category for each status. Novels you already have are linked. "
                                + "Open an added novel and choose Find in sources to read it.")
                            Button("Import novel lists") { Task { await importer.run(app: app) } }
                                .accessibilityIdentifier("novel-import-trackers")
                        }
                    }
                case let .running(done, total):
                    Section { ProgressView(value: Double(done), total: Double(max(total, 1))) }
                case .finished:
                    Section("Done") {
                        LabeledContent("Added", value: "\(importer.added)")
                        LabeledContent("Linked", value: "\(importer.linked)")
                    }
                }
                if !importer.errors.isEmpty {
                    Section("Problems") { ForEach(importer.errors, id: \.self) { Text($0).font(.footnote) } }
                }
            }
            .navigationTitle("Import from trackers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
