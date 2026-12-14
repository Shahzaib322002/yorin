import MangaData
import SwiftUI
import UniformTypeIdentifiers

/// A `.tachibk` file for the file exporter.
struct BackupDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.data]
    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration _: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// J2K's Backup and restore: automatic backups to a folder (iCloud Drive syncs them), backups
/// in that folder to restore with a tap, and manual create/restore with any file.
struct BackupSettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @State private var exporting: BackupDocument?
    @State private var importing = false
    @State private var choosingFolder = false
    @State private var working = false
    @State private var result: RestoreResult?
    @State private var paperback: PaperbackSheet?
    @State private var error: String?
    @State private var files: [URL] = []
    @AppStorage(NovelBackupPreferences.includeKey) private var includeNovels = true
    @AppStorage(NovelBackupPreferences.fullChaptersKey) private var fullNovelChapters = false
    @AppStorage(NovelBackupPreferences.restoreKey) private var restoreNovels = true

    var body: some View {
        @Bindable var backups = app.backups
        Form {
            Section {
                BackupHero(
                    lastBackup: backups.lastBackup,
                    location: backups.folderName,
                    working: working,
                    backUp: backUpNow
                )
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            Section {
                Picker("Automatic backups", selection: $backups.interval) {
                    ForEach(intervalChoices, id: \.self) { hours in
                        Text(hours == 0 ? "Off" : LibrarySettingsView.intervalTitle(hours)).tag(hours)
                    }
                }
                .onChange(of: backups.interval) { _, hours in
                    LibraryUpdater.scheduleBackgroundUpdate(
                        intervalHours: preferences.libraryUpdateInterval,
                        backupIntervalHours: hours
                    )
                }
                Stepper(
                    "Keep \(backups.slots) backup\(backups.slots == 1 ? "" : "s")",
                    value: $backups.slots,
                    in: AutomaticBackups.slotRange
                )
                Button {
                    choosingFolder = true
                } label: {
                    LabeledContent("Location", value: backups.folderName)
                }
                if let syncFolder, !backups.usesPickedFolder {
                    Button("Use the sync folder (\(syncFolder.lastPathComponent))", systemImage: "icloud") {
                        backups.setFolder(syncFolder)
                        refresh()
                    }
                }
                if backups.usesPickedFolder {
                    Button("Use this iPhone instead") {
                        backups.setFolder(nil)
                        refresh()
                    }
                }
            } header: {
                Text("Automatic backups")
            } footer: {
                Text(automaticFooter)
            }
            .themedRows()

            Section {
                Toggle("Books in backups", isOn: $includeNovels)
                Toggle("Every chapter of each novel", isOn: $fullNovelChapters).disabled(!includeNovels)
                Toggle("Restore books", isOn: $restoreNovels)
            } header: {
                Text("Books")
            } footer: {
                Text(
                    "Books are kept with their reading position, tracking and sources. By default only chapters "
                        + "you have read or bookmarked are saved; the rest come back when a source is refreshed."
                )
            }
            .themedRows()

            Section {
                if files.isEmpty {
                    Text("No backups in \(backups.folderName) yet.").foregroundStyle(.secondary)
                }
                ForEach(files, id: \.self) { file in
                    Button { Task { await restore(from: file) } } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "doc.fill").foregroundStyle(.tint).font(.title3)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(file.deletingPathExtension().lastPathComponent)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                if let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                                    Text(formattedSize(Int64(size))).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                Button("Restore from another file…", systemImage: "folder") { importing = true }
            } header: {
                Text("Restore")
            } footer: {
                Text(
                    "Yorin and Mihon-style backups (.tachibk, .proto.gz) and Paperback backups (.pas4). "
                        + "Restoring adds to your library; nothing is removed."
                )
            }
            .themedRows()

            Section {
                Button("Export a backup…", systemImage: "square.and.arrow.up") { Task { await exportBackup() } }
            } footer: {
                Text(
                    "Backups are .tachibk files, the format of TachiyomiJ2K and Mihon, so an Android library "
                        + "can be restored here and the other way round."
                )
            }
            .themedRows()
            .disabled(working)

            if working {
                Section { ProgressView("Working…") }.themedRows()
            }
            if let error {
                Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                    .themedRows()
            } else if let failure = backups.lastError {
                Section {
                    Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                } header: {
                    Text("Last automatic backup failed")
                } footer: {
                    if let date = backups.lastErrorDate {
                        Text(date.formatted(date: .abbreviated, time: .shortened))
                    }
                }
                .themedRows()
            }
            if let result {
                RestoreSummary(result: result)
            }
        }
        .navigationTitle("Backup and restore")
        .navigationBarTitleDisplayMode(.inline)
        .themedBackground()
        .onAppear(perform: refresh)
        .fileExporter(
            isPresented: Binding(get: { exporting != nil }, set: {
                if !$0 {
                    exporting = nil
                }
            }),
            document: exporting,
            contentType: .data,
            defaultFilename: Backup.fileName()
        ) { outcome in
            if case let .failure(failure) = outcome {
                error = failure.localizedDescription
            }
        }
        .sheet(item: $paperback) { PaperbackRestoreView(outcome: $0.outcome) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .item]) { outcome in
            if case let .success(url) = outcome {
                Task { await restore(from: url) }
            }
        }
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { outcome in
            if case let .success(url) = outcome {
                app.backups.setFolder(url)
                refresh()
            }
        }
    }

    /// J2K's choices, plus a value stored by an older build.
    private var intervalChoices: [Int] {
        let current = app.backups.interval
        return AutomaticBackups.intervals.contains(current) ? AutomaticBackups.intervals
            : (AutomaticBackups.intervals + [current]).sorted()
    }

    /// The sync folder, suggested as the backup location when sync is set up.
    private var syncFolder: URL? {
        app.sync.isConfigured ? app.sync.folderURL() : nil
    }

    private var automaticFooter: String {
        let last = app.backups.lastBackup.map { "Last backup \($0.formatted(.relative(presentation: .named)))." }
            ?? "No automatic backup yet."
        let next = app.backups.nextBackup.map { date in
            date <= Date() ? " Next one when the app is next opened or closed."
                : " Next one \(date.formatted(.relative(presentation: .named)))."
        } ?? ""
        return "Pick a folder in iCloud Drive to keep backups in iCloud and restore them on any device. "
            + "Backups run when the app opens or closes once the interval has passed, and sometimes in the "
            + "background when iOS allows. " + last + next
    }

    private func refresh() {
        files = app.backups.backups()
    }

    private func backUpNow() {
        Task {
            working = true
            defer { working = false }
            do {
                try await app.backups.backUpNow(app: app)
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
            refresh()
        }
    }

    private func exportBackup() async {
        working = true
        defer { working = false }
        do {
            let names = Dictionary(app.sources.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(Backup.fileName())
            defer { try? FileManager.default.removeItem(at: file) }
            try await app.database.writeBackup(
                to: file, sourceNames: names, media: NovelBackupPreferences.options(app: app)
            )
            exporting = try BackupDocument(data: Data(contentsOf: file))
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func restore(from url: URL) async {
        working = true
        defer { working = false }
        do {
            let data = try app.backups.read(url)
            if PaperbackBackup.isPaperback(data) {
                try await restorePaperback(data)
                return
            }
            let backup = try Backup.decode(data)
            let restored = try await app.database.restore(
                backup,
                includeNovels: NovelBackupPreferences.restoresNovels()
            )
            if NovelBackupPreferences.restoresNovels() {
                NovelReaderSettingsStore.applyBackup(restored.settings)
            }
            PersonalStore.shared.mergeBackupQueue(restored.queue)
            await MangaRepoBackup.restore(restored.mangaRepos, preferences: preferences, app: app)
            result = restored
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// The Paperback result sheet's item.
private struct PaperbackSheet: Identifiable {
    let id = UUID()
    let outcome: PaperbackBackup.Import
}

private extension BackupSettingsView {
    /// A Paperback `.pas4`: mapped to a backup, restored the usual way, then the result sheet offers to connect
    /// each Paperback source's titles to Yorin sources.
    func restorePaperback(_ data: Data) async throws {
        let installed = app.sources.map { (id: $0.id, name: $0.name) }
        let outcome = try PaperbackBackup.read(data, installed: installed)
        try await app.database.restore(outcome.backup, includeNovels: false)
        result = nil
        error = nil
        paperback = PaperbackSheet(outcome: outcome)
    }
}

/// The top of the backup page: when the last backup ran, where backups go, and a button to
/// back up now.
private struct BackupHero: View {
    let lastBackup: Date?
    let location: String
    let working: Bool
    let backUp: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "externaldrive.fill.badge.timemachine")
                .font(.system(size: 34))
                .foregroundStyle(palette.primary)
                .accessibilityHidden(true)
            VStack(spacing: 3) {
                Text(lastBackup.map { "Last backup \($0.formatted(.relative(presentation: .named)))" }
                    ?? "No backups yet")
                    .font(.headline)
                Text(location == "On this iPhone" ? "Saved on this iPhone" : "Saved to \(location)").font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Button(action: backUp) {
                Group {
                    if working {
                        ProgressView().tint(palette.onPrimary)
                    } else {
                        Text("Back up now").font(.body.weight(.semibold))
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 24)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: 12))
            .controlSize(.large)
            .disabled(working)
        }
        .themedCard(padding: 18)
    }
}

/// What a restore did, and which sources still need their extensions, as J2K's restore summary.
private struct RestoreSummary: View {
    let result: RestoreResult

    @Environment(AppModel.self) private var app

    var body: some View {
        let installed = Set(app.sources.map(\.id))
        let missing = result.sources.filter { !installed.contains($0.key) }
        Section("Restored") {
            LabeledContent("Manga", value: "\(result.mangaRestored)")
            LabeledContent("New chapters", value: "\(result.chaptersAdded)")
            LabeledContent("New categories", value: "\(result.categoriesCreated)")
            if result.novelsRestored > 0 || result.novelChaptersAdded > 0 {
                LabeledContent("Books", value: "\(result.novelsRestored)")
                LabeledContent("New novel chapters", value: "\(result.novelChaptersAdded)")
            }
        }
        .themedRows()
        if !missing.isEmpty {
            Section {
                ForEach(missing.sorted { $0.value < $1.value }, id: \.key) { id, name in
                    Text(name.isEmpty ? "Source \(id)" : name)
                }
            } header: {
                Text("Missing sources")
            } footer: {
                Text(
                    "Install these extensions from Browse → Extensions to update and read their manga. "
                        + "Until then they show in your library with their saved details."
                )
            }
            .themedRows()
        }
        if !result.errors.isEmpty {
            Section("Errors") {
                ForEach(result.errors, id: \.self) { Text($0).font(.footnote) }
            }
            .themedRows()
        }
    }
}
