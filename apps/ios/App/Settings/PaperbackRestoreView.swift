import MangaData
import SwiftUI

/// What a Paperback restore brought in, with each Paperback source's titles to move onto a Yorin source. Shown
/// as a sheet after `BackupSettingsView` restores a `.pas4` (docs/design/paperback-import).
struct PaperbackRestoreView: View {
    let outcome: PaperbackBackup.Import

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    /// Titles still stored under each placeholder source; a source whose titles all moved reads as done.
    @State private var remaining: [Int64: Int] = [:]
    @State private var batch: BatchMigrationSelection?

    /// The sources with titles still on their placeholder (all of them until `refresh` has counted).
    private var toConnect: [PaperbackBackup.Source] {
        outcome.sources.filter { remaining[$0.id] != 0 }
    }

    /// The installed source a Paperback source's name matches, as a migration target.
    private func target(_ source: PaperbackBackup.Source) -> SourceItem? {
        guard let installedID = source.installedID else { return nil }
        return app.sources.first { $0.id == installedID }.map(SourceItem.init)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    header
                    counts
                    if !outcome.sources.isEmpty {
                        sources
                    }
                }
                .padding(16)
            }
            .themedBackground()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
            .navigationDestination(item: $batch) { BatchMigrationFlow(selection: $0) }
            // Also when coming back from Find or a migration, so a fully migrated source reads as done.
            .onAppear { Task { await refresh() } }
        }
    }

    private var header: some View {
        VStack(spacing: 6) {
            Image(systemName: "checkmark")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(palette.primary)
                .accessibilityHidden(true)
            Text("Restored from Paperback").font(.title2.weight(.bold))
            Text("Your titles, categories and reading progress are in your library.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private var counts: some View {
        VStack(spacing: 0) {
            countRow("Titles", outcome.titles)
            Divider()
            countRow("Categories", outcome.categories)
            Divider()
            countRow("Chapters", outcome.chapters)
            Divider()
            countRow("Read", outcome.read)
        }
        .themedCard(padding: 0)
    }

    private func countRow(_ title: String, _ value: Int) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text("\(value)").foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("SOURCES TO CONNECT · \(outcome.sources.count)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            VStack(spacing: 0) {
                ForEach(Array(outcome.sources.enumerated()), id: \.element.id) { index, source in
                    if index > 0 {
                        Divider().padding(.leading, 62)
                    }
                    row(source)
                }
            }
            .themedCard(padding: 0)
            Text(
                "Paperback extensions don't run in Yorin. Titles show in your library with their saved details "
                    + "and progress. Find moves each one to a Yorin source by title and keeps what you read."
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            if !outcome.sources.isEmpty {
                Button(action: findAll) {
                    Text("Find all on my sources")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 28)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.roundedRectangle(radius: 14))
                .controlSize(.large)
                .disabled(toConnect.isEmpty)
                .padding(.top, 8)
            }
        }
    }

    private func row(_ source: PaperbackBackup.Source) -> some View {
        let moved = remaining[source.id] == 0
        let count = remaining[source.id] ?? source.titles
        let titles = count == 1 ? "1 title" : "\(count) titles"
        let match = target(source)
        return HStack(spacing: 12) {
            SourceIcon(name: source.name, url: app.source(id: source.id)?.iconURL, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(source.name).lineLimit(1)
                Text(moved ? "moved to other sources"
                    : match.map { "\(titles) · Same name as \($0.name)" } ?? "\(titles) · not installed")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if moved {
                Label("Done", systemImage: "checkmark")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            } else {
                if let match {
                    Button { find(source, in: match) } label: { findLabel }
                        .buttonStyle(.plain)
                } else {
                    NavigationLink {
                        SourceMigrationView(sourceID: source.id)
                    } label: { findLabel }
                        .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var findLabel: some View {
        Text("Find")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(palette.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(palette.primary.opacity(0.16), in: Capsule())
    }

    /// Migrates the source's titles straight to the installed source with the same name.
    private func find(_ source: PaperbackBackup.Source, in target: SourceItem) {
        Task {
            let library = await ((try? app.database.library()) ?? []).filter { $0.manga.source == source.id }
            guard !library.isEmpty else { return }
            batch = BatchMigrationSelection(items: library, targets: [target])
        }
    }

    private func refresh() async {
        guard let library = try? await app.database.library() else { return }
        var counts: [Int64: Int] = [:]
        for source in outcome.sources {
            counts[source.id] = library.filter { $0.manga.source == source.id }.count
        }
        remaining = counts
    }

    private func findAll() {
        Task {
            let pending = toConnect
            let ids = Set(pending.map(\.id))
            let library = await ((try? app.database.library()) ?? []).filter { ids.contains($0.manga.source) }
            guard !library.isEmpty else { return }
            // The same-name matches are the targets when every pending source has one; otherwise pick them.
            let matches = pending.map(target)
            var targets: [SourceItem] = []
            for case let match? in matches where !targets.contains(match) {
                targets.append(match)
            }
            batch = BatchMigrationSelection(
                items: library,
                targets: matches.allSatisfy { $0 != nil } && !targets.isEmpty ? targets : nil
            )
        }
    }
}
