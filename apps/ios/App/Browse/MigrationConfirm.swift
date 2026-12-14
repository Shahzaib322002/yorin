import MangaData
import SwiftUI

/// J2K's migration options: what to carry over, then Copy or Migrate.
struct MigrationConfirmSheet: View {
    let from: MangaRecord
    let to: MangaRecord
    let current: ChapterSummary?
    let target: MigrationChapterModel.Load?
    let confirm: (MigrationOptions, Bool) -> Void
    /// A Back button, for when the sheet replaces another one's content.
    var back: (() -> Void)?

    @AppStorage("migrate_flags") private var flags = MigrationOptions.all.rawValue

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("From") {
                        summary(title: from.title, detail: current?.text)
                    }
                    LabeledContent("To") {
                        summary(title: to.title, detail: targetDetail)
                    }
                }
                Section("Carry over") {
                    toggle("Chapters", .chapters)
                    toggle("Categories", .categories)
                    toggle("Tracking", .tracking)
                }
                Section {
                    Button("Migrate") { confirm(MigrationOptions(rawValue: flags), true) }
                    Button("Copy") { confirm(MigrationOptions(rawValue: flags), false) }
                } footer: {
                    Text("Migrate removes the old entry from your library; Copy keeps both.")
                }
            }
            .navigationTitle("Migration")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let back {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Back", action: back)
                    }
                }
            }
        }
    }

    private var targetDetail: String {
        switch target {
        case let .loaded(summary): summary.text
        case .failed: "Chapters unavailable"
        case .loading, nil: "Counting chapters…"
        }
    }

    private func summary(title: String, detail: String?) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(title).multilineTextAlignment(.trailing)
            if let detail {
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func toggle(_ title: String, _ option: MigrationOptions) -> some View {
        Toggle(title, isOn: Binding(
            get: { MigrationOptions(rawValue: flags).contains(option) },
            set: { on in
                var options = MigrationOptions(rawValue: flags)
                if on {
                    options.insert(option)
                } else {
                    options.remove(option)
                }
                flags = options.rawValue
            }
        ))
    }
}

/// Moves or copies one library entry onto another manga: J2K's `MigrationProcessAdapter`.
@MainActor
enum MigrationRunner {
    /// Fetches the target's details and chapters, then carries over what `options` say.
    /// Returns the target's ID, or nil when either manga or the target's source is missing.
    static func migrate(
        from old: MangaRecord,
        to target: MangaRecord,
        options: MigrationOptions,
        replace: Bool,
        copyCover: Bool = true,
        app: AppModel
    ) async throws -> Int64? {
        guard let targetID = target.id, let oldID = old.id,
              let source = app.catalog(id: target.source) else { return nil }
        // The new entry needs its chapters before read state can carry over.
        let update = try await source.mangaUpdate(
            target.sManga,
            chapters: [],
            fetchDetails: true,
            fetchChapters: true
        )
        if let updated = try await app.database.updateDetails(mangaID: targetID, from: update.manga),
           !update.chapters.isEmpty {
            try await app.database.syncChapters(update.chapters, manga: updated)
        }
        try await app.database.migrate(from: oldID, to: targetID, options: options, replace: replace)
        // A custom cover follows the series, as J2K's migration copies it.
        if copyCover {
            try? CustomCovers.shared.copy(from: oldID, to: targetID)
        }
        if replace {
            CustomCovers.shared.reset(mangaID: oldID)
        }
        return targetID
    }
}
