import SwiftUI

/// Which half of "Track your library" shows.
enum LibraryTrackingScope: String, CaseIterable, Identifiable {
    case manga = "Manga"
    case anime = "Anime"
    case tv = "Movies & TV"

    var id: String {
        rawValue
    }
}

/// "Track your library" → Anime: pick AniList or MyAnimeList and import its anime list into the media library.
/// Entries no installed source has are listed so they can be found by hand. Doubles as onboarding.
struct AnimeListImportSections: View {
    @Environment(AppModel.self) private var app
    @State private var tracker: TrackerID?

    private var importer: AnimeListImporter {
        app.mediaTracking.importer
    }

    private var trackers: [TrackerID] {
        [.aniList, .myAnimeList].filter(app.tracking.isLoggedIn)
    }

    var body: some View {
        if trackers.isEmpty {
            Section {
                Text("Log in to AniList or MyAnimeList in Settings → Tracking to import your anime lists.")
                    .foregroundStyle(.secondary)
            }
            .themedRows()
        } else {
            Section {
                Picker("Import from", selection: Binding { tracker ?? trackers[0] } set: { tracker = $0 }) {
                    ForEach(trackers) { Text($0.name).tag($0) }
                }
                if importer.isRunning {
                    progressRow
                    Button("Stop", role: .destructive) { importer.cancel() }
                } else {
                    Button("Import anime list", systemImage: "square.and.arrow.down") {
                        importer.start(tracker ?? trackers[0], service: .live(app: app))
                    }
                    .accessibilityIdentifier("anime-import-start")
                }
            } footer: {
                Text("Each entry goes into Watching, Plan to watch, Completed or On hold, matched to an installed "
                    + "anime source by title, year and MyAnimeList id, and stays linked to the tracker. Dropped "
                    + "entries are skipped.")
            }
            .themedRows()
            if let error = importer.error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.footnote)
                }
                .themedRows()
            }
            if importer.phase == .finished {
                resultSections
            }
        }
    }

    @ViewBuilder
    private var progressRow: some View {
        if case let .importing(done, total) = importer.phase {
            ProgressView(value: Double(done), total: Double(max(total, 1))) {
                Text("Importing \(done + 1) of \(total)")
            }
        } else {
            HStack {
                ProgressView()
                Text("Loading your list…").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var resultSections: some View {
        Section {
            LabeledContent("Added", value: "\(importer.added.count)")
            LabeledContent("Already in your library", value: "\(importer.alreadyThere)")
            LabeledContent("Not found on a source", value: "\(importer.unmatched.count)")
            if importer.skippedDropped > 0 {
                LabeledContent("Dropped (skipped)", value: "\(importer.skippedDropped)")
            }
        } header: {
            Text("Done")
        }
        .themedRows()
        if !importer.unmatched.isEmpty {
            Section {
                ForEach(importer.unmatched, id: \.remoteID) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title).font(.subheadline.weight(.semibold))
                        Text(entry.status.title(for: entry.tracker)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Not matched")
            } footer: {
                Text("Search for these in Browse; adding one and tracking it links it to the same entry.")
            }
            .themedRows()
        }
    }
}
