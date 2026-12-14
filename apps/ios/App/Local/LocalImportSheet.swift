import MangaCore
import SwiftUI
import UniformTypeIdentifiers

extension LocalImport {
    /// What the Files picker offers: comic archives, zips, folders and images.
    static var contentTypes: [UTType] {
        [UTType(filenameExtension: "cbz"), .zip, .folder, .image].compactMap(\.self)
    }

    /// What the Files picker offers in the Novels mode: EPUB and PDF books (imported by `NovelImporter`).
    static var novelContentTypes: [UTType] {
        [UTType(filenameExtension: "epub") ?? .data, .pdf]
    }
}

/// One batch of picked files waiting for the import sheet.
struct LocalImportRequest: Identifiable {
    let id = UUID()
    let urls: [URL]
}

extension View {
    /// The Files picker for importing into the local source (several files or folders at
    /// once), then the import sheet. `finished` gets the series folders written to.
    func localImporter(
        isPresented: Binding<Bool>,
        finished: @escaping @MainActor ([String]) -> Void
    ) -> some View {
        modifier(LocalImporter(isPresented: isPresented, finished: finished))
    }

    /// Imports .cbz and .zip files opened in the app from elsewhere ("Open in", the share
    /// sheet), then opens what was imported.
    func localImportOnOpen() -> some View {
        modifier(LocalImportOnOpen())
    }
}

private struct LocalImporter: ViewModifier {
    @Binding var isPresented: Bool
    let finished: @MainActor ([String]) -> Void

    @State private var request: LocalImportRequest?
    @State private var error: String?

    func body(content: Content) -> some View {
        content
            .fileImporter(
                isPresented: $isPresented,
                allowedContentTypes: LocalImport.contentTypes,
                allowsMultipleSelection: true
            ) { result in
                switch result {
                case let .success(urls) where !urls.isEmpty: request = LocalImportRequest(urls: urls)
                case .success: break
                case let .failure(failure): error = failure.localizedDescription
                }
            }
            .sheet(item: $request) { request in
                LocalImportSheet(urls: request.urls, finished: finished)
                    .themedRoot()
            }
            .alert("Couldn't open the files", isPresented: Binding(
                get: { error != nil },
                set: {
                    if !$0 {
                        error = nil
                    }
                }
            )) {} message: {
                Text(error ?? "")
            }
    }
}

private struct LocalImportOnOpen: ViewModifier {
    @Environment(AppModel.self) private var app
    @State private var request: LocalImportRequest?

    func body(content: Content) -> some View {
        content
            .onOpenURL { url in
                guard url.isFileURL,
                      LocalSource.archiveExtensions.contains(url.pathExtension.lowercased()) else { return }
                request = LocalImportRequest(urls: [url])
            }
            .sheet(item: $request, onDismiss: removeInboxCopies) { request in
                LocalImportSheet(urls: request.urls) { series in
                    Task { await open(series) }
                }
                .themedRoot()
            }
    }

    /// The imported series' details page when there is one, else the local source.
    private func open(_ series: [String]) async {
        guard series.count == 1, let folder = series.first,
              let page = try? await app.localSource.search(page: 1, query: folder, filters: []),
              let manga = page.mangas.first(where: { $0.url == folder }),
              let record = try? await app.database.networkToLocalManga(manga, source: LocalSource.sourceID),
              let id = record.id
        else {
            app.continuity.open(.source(id: LocalSource.sourceID, listing: .popular))
            return
        }
        app.continuity.open(.manga(id: id))
    }

    /// Files shared with "Copy to" land in Documents/Inbox, which the Files app shows; the
    /// local folder has its own copy by now.
    private func removeInboxCopies() {
        let inbox = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Inbox")
        try? FileManager.default.removeItem(at: inbox)
    }
}

/// Reviews what was picked, asks for the series name for loose chapters, copies with progress
/// and lists what failed.
struct LocalImportSheet: View {
    let urls: [URL]
    let finished: @MainActor ([String]) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @State private var plan: LocalImport.Plan?
    @State private var seriesName = ""
    @State private var progress: (done: Int, total: Int)?
    @State private var outcome: LocalImport.Outcome?

    var body: some View {
        NavigationStack {
            Form {
                if let outcome {
                    results(outcome)
                } else if let progress {
                    copying(progress)
                } else if let plan {
                    review(plan)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .themedBackground()
            .navigationTitle("Import to local source")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .interactiveDismissDisabled(progress != nil && outcome == nil)
        }
        .presentationDetents([.medium, .large])
        .formSheetSizing()
        .task {
            guard plan == nil else { return }
            let urls = urls
            let made = await Task.detached { LocalImport.plan(for: urls) }.value
            plan = made
            seriesName = made.suggestedName
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if let outcome {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    dismiss()
                    finished(outcome.series)
                }
            }
        } else if progress == nil {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Import") { start() }
                    .disabled(plan?.isEmpty ?? true
                        || (plan?.needsName == true && seriesName.trimmingCharacters(in: .whitespaces).isEmpty))
            }
        }
    }

    @ViewBuilder
    private func review(_ plan: LocalImport.Plan) -> some View {
        if plan.needsName {
            Section {
                TextField("Series name", text: $seriesName)
                    .textInputAutocapitalization(.words)
                ForEach(plan.loose) { item in
                    row(item)
                }
            } header: {
                Text("Series")
            } footer: {
                Text("These are added as chapters of one series. An existing series with this name gets them added.")
            }
            .themedRows()
        }
        if !plan.seriesFolders.isEmpty {
            Section {
                ForEach(plan.seriesFolders) { item in
                    row(item)
                }
            } header: {
                Text("Series folders")
            } footer: {
                Text("Each folder becomes a series under its own name.")
            }
            .themedRows()
        }
        if !plan.unsupported.isEmpty {
            Section {
                ForEach(plan.unsupported, id: \.self) { url in
                    Label(url.lastPathComponent, systemImage: "xmark.circle").foregroundStyle(.secondary)
                }
            } header: {
                Text("Skipped")
            } footer: {
                Text("Only CBZ and ZIP archives, folders of images and images can be imported.")
            }
            .themedRows()
        }
    }

    private func row(_ item: LocalImport.Item) -> some View {
        Label {
            Text(item.name).lineLimit(2)
        } icon: {
            Image(systemName: icon(item.kind)).foregroundStyle(palette.primary)
        }
    }

    private func icon(_ kind: LocalImport.Kind) -> String {
        switch kind {
        case .archive: "doc.zipper"
        case .chapterFolder: "folder"
        case .seriesFolder: "books.vertical"
        case .image: "photo"
        }
    }

    private func copying(_ progress: (done: Int, total: Int)) -> some View {
        Section {
            ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1))) {
                Text("Copying \(min(progress.done + 1, progress.total)) of \(progress.total)…")
            }
        }
        .themedRows()
    }

    @ViewBuilder
    private func results(_ outcome: LocalImport.Outcome) -> some View {
        Section {
            Label(
                outcome.imported == 1 ? "Imported 1 item" : "Imported \(outcome.imported) items",
                systemImage: outcome.failures.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle.fill"
            )
            .foregroundStyle(outcome.failures.isEmpty ? palette.primary : .orange)
            ForEach(outcome.series, id: \.self) { name in
                Label(name, systemImage: "books.vertical")
            }
        }
        .themedRows()
        if !outcome.failures.isEmpty {
            Section("Failed") {
                ForEach(outcome.failures) { failure in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(failure.name)
                        Text(failure.message).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .themedRows()
        }
    }

    private func start() {
        guard let plan else { return }
        let name = seriesName.trimmingCharacters(in: .whitespacesAndNewlines)
        let root = app.localSource.root
        progress = (0, plan.stepCount)
        Task {
            let (stream, continuation) = AsyncStream<(Int, Int)>.makeStream()
            let work = Task.detached {
                let result = LocalImport.perform(plan, seriesName: name, root: root) { continuation.yield(($0, $1)) }
                continuation.finish()
                return result
            }
            for await step in stream {
                progress = step
            }
            outcome = await work.value
        }
    }
}
