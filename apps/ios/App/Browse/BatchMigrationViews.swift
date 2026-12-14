import MangaData
import SwiftUI
import UIKit

/// The series picked in a source's migration list, for the batch flow.
struct BatchMigrationSelection: Hashable, Identifiable {
    let items: [LibraryManga]
    /// Sources to search without asking: set when the target is already known (a Paperback source's same-name match).
    var targets: [SourceItem]?
    let id = UUID()

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

/// What a batch migration carries over and how, remembered between runs. `migrate_flags` is shared with the
/// single-series sheet.
struct BatchMigrationSettings {
    static let flagsKey = "migrate_flags"
    static let replaceKey = "migrate_replace"
    static let coverKey = "migrate_custom_cover"
    static let downloadsKey = "migrate_delete_downloads"

    var options: MigrationOptions
    /// Migrate (the old entry leaves the library) rather than Copy (both stay).
    var replace: Bool
    var copyCover: Bool
    /// Deletes the old entry's downloaded chapters after a Migrate.
    var deleteDownloads: Bool

    static func current(_ defaults: UserDefaults = .standard) -> BatchMigrationSettings {
        BatchMigrationSettings(
            options: MigrationOptions(rawValue: defaults.object(forKey: flagsKey) as? Int ?? MigrationOptions.all
                .rawValue),
            replace: defaults.object(forKey: replaceKey) as? Bool ?? true,
            copyCover: defaults.object(forKey: coverKey) as? Bool ?? true,
            deleteDownloads: defaults.object(forKey: downloadsKey) as? Bool ?? false
        )
    }
}

enum BatchMigrationError: LocalizedError {
    case sourceMissing

    var errorDescription: String? {
        "The source of the series or of its match isn't installed."
    }
}

/// The batch options on the source picker: what to carry over, Migrate or Copy, and downloads.
struct BatchMigrationOptionsSections: View {
    @AppStorage(BatchMigrationSettings.flagsKey) private var flags = MigrationOptions.all.rawValue
    @AppStorage(BatchMigrationSettings.replaceKey) private var replace = true
    @AppStorage(BatchMigrationSettings.coverKey) private var copyCover = true
    @AppStorage(BatchMigrationSettings.downloadsKey) private var deleteDownloads = false

    var body: some View {
        Section("Carry over") {
            flag("Chapters and read progress", .chapters)
            flag("Categories", .categories)
            flag("Tracking", .tracking)
            Toggle("Custom cover", isOn: $copyCover)
        }
        .themedRows()
        Section {
            Picker("When migrating", selection: $replace) {
                Text("Migrate").tag(true)
                Text("Copy").tag(false)
            }
            .pickerStyle(.segmented)
            if replace {
                Toggle("Delete downloads of the old entries", isOn: $deleteDownloads)
            }
        } footer: {
            Text(replace
                ? "Migrate removes the old entries from your library; Copy keeps both."
                : "Copy keeps the old entries in your library next to the new ones.")
        }
        .themedRows()
    }

    private func flag(_ title: String, _ option: MigrationOptions) -> some View {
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

/// Batch migration: first the target sources and options, then the list of matches.
struct BatchMigrationFlow: View {
    let selection: BatchMigrationSelection

    @State private var sources: [SourceItem]?

    var body: some View {
        if let sources = sources ?? selection.targets {
            BatchMigrationView(items: selection.items, sources: sources)
        } else {
            PreMigrationView(
                excluding: selection.items.first?.manga.source ?? 0,
                batchCount: selection.items.count
            ) { sources = $0 }
        }
    }
}

/// One row per series with the best match found, then "Migrate all" with progress and a summary.
private struct BatchMigrationView: View {
    let items: [LibraryManga]
    let sources: [SourceItem]

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var model: BatchMigrationModel?
    @State private var active: BatchMigrationQueue.Item?
    @State private var manual: BatchMigrationQueue.Item?
    @State private var confirmingCancel = false

    var body: some View {
        Group {
            if let model {
                content(model)
            } else {
                ProgressView()
            }
        }
        .themedBackground()
        .navigationTitle("Batch migration")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .task {
            guard model == nil else { return }
            let created = BatchMigrationModel(manga: items.map(\.manga), sources: sources, services: services)
            model = created
            await created.startSearching()
        }
    }

    private func content(_ model: BatchMigrationModel) -> some View {
        List {
            header(model)
            Section {
                ForEach(model.queue.items) { item in
                    Button {
                        active = item
                    } label: {
                        BatchMigrationRow(item: item, oldChapters: chapters(item.id), sources: sources)
                    }
                    .buttonStyle(.plain)
                    .disabled(model.phase == .migrating)
                    .swipeActions(edge: .trailing) {
                        if model.phase != .migrating, item.outcome != .migrated {
                            Button(item.skipped ? "Include" : "Skip") {
                                model.setSkipped(item.id, !item.skipped)
                            }
                            .tint(item.skipped ? palette.primary : .orange)
                        }
                    }
                }
            }
            .themedRows()
        }
        .navigationBarBackButtonHidden(model.phase == .migrating)
        .safeAreaInset(edge: .bottom) { bottomBar(model) }
        .overlay {
            if model.phase == .migrating {
                progressCard(model)
            }
        }
        .confirmationDialog(
            active?.manga.title ?? "",
            isPresented: Binding(get: { active != nil }, set: {
                if !$0 {
                    active = nil
                }
            }),
            titleVisibility: .visible,
            presenting: active
        ) { item in
            Button(item.candidate == nil ? "Search manually" : "Change match") { manual = item }
            if item.outcome != .migrated {
                Button(item.skipped ? "Include in migration" : "Skip this series") {
                    model.setSkipped(item.id, !item.skipped)
                }
            }
        } message: { item in
            if case let .failed(message) = item.outcome {
                Text("Last attempt failed: \(message)")
            } else if let candidate = item.candidate {
                Text("Match: \(candidate.manga.title) on \(candidate.sourceName)")
            }
        }
        .sheet(item: $manual) { item in
            NavigationStack {
                MigrationResultsView(manga: item.manga, sources: sources, editSources: {}) { picked in
                    manual = nil
                    let source = sources.first { $0.id == picked.manga.source }
                    Task { await model.choose(item.id, manga: picked.manga, source: source) }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { manual = nil }
                    }
                }
            }
        }
        .alert("Stop migrating?", isPresented: $confirmingCancel) {
            Button("Stop", role: .destructive) { model.cancelMigration() }
            Button("Keep going", role: .cancel) {}
        } message: {
            Text("Series already migrated stay migrated. The ones running now finish first.")
        }
    }

    @ViewBuilder
    private func header(_ model: BatchMigrationModel) -> some View {
        let queue = model.queue
        Section {
            if model.phase == .finished {
                summary(model)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Found \(queue.found) of \(queue.total)")
                        .font(.headline)
                    if queue.isSearching {
                        ProgressView(value: Double(queue.searched), total: Double(max(queue.total, 1)))
                            .tint(palette.primary)
                        Text("Searching \(sources.count == 1 ? "1 source" : "\(sources.count) sources") in order, "
                            + "\(BatchMigrationModel.searchConcurrency) series at a time…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        let skipped = queue.items.count(where: \.skipped)
                        let missing = queue.total - queue.found
                        Text(
                            [
                                missing > 0 ? "\(missing) without a match" : nil,
                                skipped > 0 ? "\(skipped) skipped" : nil,
                                "tap a series to change its match",
                            ]
                            .compactMap(\.self)
                            .joined(separator: " · ")
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .themedRows()
    }

    @ViewBuilder
    private func summary(_ model: BatchMigrationModel) -> some View {
        let summary = model.queue.summary
        VStack(alignment: .leading, spacing: 10) {
            Text(model.cancelled ? "Migration stopped" : "Migration finished").font(.headline)
            HStack(spacing: 16) {
                stat("\(summary.migrated)", "Migrated", .green)
                stat("\(summary.skipped)", "Skipped", .secondary)
                stat("\(summary.failed)", "Failed", summary.failed > 0 ? .red : .secondary)
            }
            HStack {
                if summary.failed > 0 {
                    Button("Retry \(summary.failed) failed") {
                        model.retryFailed()
                        Task { await model.migrateAll() }
                    }
                    .buttonStyle(.bordered)
                }
                Button("Back to list") { model.backToList() }
                    .buttonStyle(.bordered)
            }
            .controlSize(.small)
        }
        .padding(.vertical, 4)
    }

    private func stat(_ value: String, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title2.weight(.bold)).foregroundStyle(color)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func bottomBar(_ model: BatchMigrationModel) -> some View {
        let queue = model.queue
        switch model.phase {
        case .matching:
            VStack(spacing: 8) {
                if queue.isSearching {
                    Button("Stop searching") { model.stopSearching() }
                        .font(.subheadline)
                }
                Button {
                    Task { await model.migrateAll() }
                } label: {
                    let count = queue.ready.count
                    Text(count == 1 ? "Migrate 1 series" : "Migrate all \(count)")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(queue.ready.isEmpty || queue.isSearching)
            }
            .padding()
        case .migrating:
            EmptyView()
        case .finished:
            Button {
                dismiss()
            } label: {
                Text("Done").frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .padding()
        }
    }

    private func progressCard(_ model: BatchMigrationModel) -> some View {
        VStack(spacing: 12) {
            Text("Migrating \(min(model.migratedInRun + 1, model.runTotal)) of \(model.runTotal)")
                .font(.headline)
                .monospacedDigit()
            ProgressView(value: Double(model.migratedInRun), total: Double(max(model.runTotal, 1)))
                .tint(palette.primary)
            Text("Keep Yorin open until it finishes. It goes on for a while in the background.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Cancel", role: .cancel) { confirmingCancel = true }
                .buttonStyle(.bordered)
                .disabled(model.cancelled)
        }
        .padding(20)
        .frame(maxWidth: 320)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(radius: 12)
        .padding()
    }

    private func chapters(_ id: Int64) -> Int? {
        items.first { $0.id == id }?.totalChapters
    }

    // MARK: Services

    private var services: BatchMigrationModel.Services {
        let app = app
        return BatchMigrationModel.Services(
            search: { source, query in
                guard let catalog = app.catalog(id: source.id) else { return [] }
                return try await catalog.search(page: 1, query: query, filters: []).mangas
            },
            resolve: { manga, sourceID in
                try await app.database.networkToLocalManga(manga, source: sourceID)
            },
            chapters: { manga in
                guard let source = app.catalog(id: manga.source),
                      let chapters = try? await source.chapters(manga.sManga) else { return nil }
                return ChapterSummary(chapters: chapters, mangaTitle: manga.title)
            },
            migrate: { old, target in
                let settings = BatchMigrationSettings.current()
                let migrated = try await MigrationRunner.migrate(
                    from: old,
                    to: target,
                    options: settings.options,
                    replace: settings.replace,
                    copyCover: settings.copyCover,
                    app: app
                )
                guard migrated != nil else { throw BatchMigrationError.sourceMissing }
                if settings.replace, settings.deleteDownloads, let oldID = old.id,
                   let chapters = try? await app.database.chapters(mangaID: oldID) {
                    let sourceName = await app.sourceName(id: old.source)
                    app.downloads.delete(chapters, manga: old, sourceName: sourceName)
                }
            },
            backgroundActivity: { name in
                let application = UIApplication.shared
                application.isIdleTimerDisabled = true
                var identifier = UIBackgroundTaskIdentifier.invalid
                identifier = application.beginBackgroundTask(withName: name) {
                    application.endBackgroundTask(identifier)
                    identifier = .invalid
                }
                return {
                    application.isIdleTimerDisabled = false
                    if identifier != .invalid {
                        application.endBackgroundTask(identifier)
                    }
                }
            }
        )
    }
}

/// Old series → its match: covers, titles, source and chapter counts, and the row's state.
private struct BatchMigrationRow: View {
    let item: BatchMigrationQueue.Item
    let oldChapters: Int?
    let sources: [SourceItem]

    @Environment(AppModel.self) private var app
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            side(
                coverURL: item.manga.coverURL,
                sourceID: item.manga.source,
                title: item.manga.title,
                detail: oldChapters.map { $0 == 1 ? "1 chapter" : "\($0) chapters" }
            )
            Image(systemName: "arrow.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.tertiary)
            match
            Spacer(minLength: 0)
            status
        }
        .padding(.vertical, 2)
        .opacity(item.skipped ? 0.45 : 1)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var match: some View {
        switch item.search {
        case .waiting:
            placeholder("Waiting…")
        case .searching:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Searching…").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case let .found(candidate):
            side(
                coverURL: candidate.manga.coverURL,
                sourceID: candidate.sourceID,
                title: candidate.manga.title,
                detail: [candidate.sourceName, candidate.chapters.map(\.text) ?? "counting chapters…"]
                    .filter { !$0.isEmpty }
                    .joined(separator: " · ")
            )
        case .notFound:
            VStack(alignment: .leading, spacing: 2) {
                Text("No match").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                Text("Tap to search manually").font(.caption2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var status: some View {
        if item.skipped {
            Text("Skipped").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
        } else {
            switch item.outcome {
            case .pending:
                EmptyView()
            case .migrating:
                ProgressView().controlSize(.small)
            case .migrated:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    .accessibilityLabel("Migrated")
            case .failed:
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
                    .accessibilityLabel("Failed")
            }
        }
    }

    private func placeholder(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func side(coverURL: String?, sourceID: Int64, title: String, detail: String?) -> some View {
        HStack(spacing: 8) {
            CoverImage(url: coverURL, referer: app.referer(sourceID: sourceID), cornerRadius: 5)
                .frame(width: 34)
                .coverFrame(cornerRadius: 5)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption.weight(.semibold)).lineLimit(2)
                if let detail {
                    Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
