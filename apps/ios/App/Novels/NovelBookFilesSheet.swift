import MangaData
import NovelCore
import NovelRuntime
import Observation
import SwiftUI

/// The "Download book" flow of a plugin novel: asks the plugin for its whole-novel files (`getBookFiles`), downloads
/// the one picked natively, and imports it as a book next to the web novel (docs/NOVELS_PLAN.md, "Book files").
@MainActor
@Observable
final class NovelBookFilesModel {
    enum Listing {
        case loading
        case ready([NovelBookFile])
        case failed(NovelFailure)
    }

    enum Transfer: Equatable {
        /// Before the bytes flow: the row's phase text ("Waiting for the download link — 12s", a check, a restart).
        case working(String)
        case downloading(NovelBookFileProgress)
        case importing
        case done(novelID: Int64)
        case failed(NovelFailure)
    }

    /// The download that holds the one slot: its row, its task and the flow that keeps the row through a check.
    struct Active {
        let id: String
        let task: Task<Void, Never>
        let flow: NovelDownloadFlow<NovelDownloadedBook>
    }

    let novel: NovelRecord
    private(set) var listing = Listing.loading
    private(set) var transfers: [String: Transfer] = [:]
    /// The book that took this novel's place (a files-only entry left the library for it): the page shows it instead.
    private(set) var replacedBy: Int64?
    @ObservationIgnored private var site = ""
    @ObservationIgnored private var running: Active?
    /// A check window the flow asks the sheet to show at this address (the sheet shows it, then calls `windowClosed`).
    private(set) var pendingCheck: URL?
    @ObservationIgnored private var checkWaiter: (host: String, continuation: CheckedContinuation<Bool, Never>)?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    /// "Download & read": a single file starts at once, and the finished book opens.
    let readWhenDone: Bool
    @ObservationIgnored private let downloader: NovelBookFileDownloader

    init(
        novel: NovelRecord,
        readWhenDone: Bool = false,
        downloader: NovelBookFileDownloader = NovelBookFileDownloader(browser: NovelHub.browserSupport)
    ) {
        self.novel = novel
        self.readWhenDone = readWhenDone
        self.downloader = downloader
    }

    /// Whether a download or import is running (one at a time).
    var busy: Bool {
        running != nil
    }

    /// Asks the plugin once per opening of the sheet: a second call (the page behind refreshed, the view came back)
    /// does nothing while the request runs or has answered; only `force` (Try again, a passed check) asks again. The
    /// request is not tied to a view's task, so a view update cannot cancel it half way; `stop` ends it.
    func load(app: AppModel, force: Bool = false) {
        guard loadTask == nil || force else { return }
        loadTask?.cancel()
        listing = .loading
        loadTask = Task { [self] in
            await fetchListing(app: app)
        }
    }

    /// Ends the request and the download (the sheet closed).
    func stop() {
        loadTask?.cancel()
        loadTask = nil
        cancel()
    }

    private func fetchListing(app: AppModel) async {
        #if DEBUG
            if let preview = Self.debugPreview() {
                listing = .ready(preview.files)
                transfers = preview.transfers
                return
            }
        #endif
        do {
            let plugin = try await app.novels.plugin(sourceID: novel.sourceID)
            site = NovelHub.effectiveSite(
                declared: plugin.description.site,
                pluginID: plugin.description.id,
                known: [novel.url]
            )
            let files = try await plugin.bookFiles(path: novel.url)
            guard !Task.isCancelled else { return }
            listing = .ready(files)
            if readWhenDone, files.count == 1, let only = files.first {
                download(only, app: app)
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            listing = .failed(NovelFailure(
                error,
                site: app.novels.effectiveSite(sourceID: novel.sourceID, known: [novel.url])
            ))
        }
    }

    /// One press of Download: the flow keeps the row through a browser check (hidden check, then the visible window at
    /// the failed address, then the same download again) and ends in the book, a per-row failure or a cancel. The
    /// download registers before the plugin resolves the file, so Cancel works during the resolve and a second
    /// download cannot start.
    func download(_ file: NovelBookFile, app: AppModel) {
        guard running == nil else { return }
        transfers[file.id] = .working(NovelResolveProgress(phase: "preparing").text)
        let id = file.id
        let resolved = ResolvedFile()
        let flow = makeFlow(for: file, app: app, resolved: resolved)
        let task = Task { [self] in
            let outcome = try? await flow.run()
            switch outcome {
            case let .done(book):
                await finish(book, file: file, app: app)
            case let .failed(text, challenge):
                var failure = NovelFailure(message: text)
                failure.challenge = challenge
                transfers[id] = .failed(failure)
            case .cancelled, nil:
                transfers[id] = nil
            }
            running = nil
        }
        running = Active(id: id, task: task, flow: flow)
    }

    private func makeFlow( // swiftlint:disable:this function_body_length
        for file: NovelBookFile,
        app: AppModel,
        resolved: ResolvedFile
    ) -> NovelDownloadFlow<NovelDownloadedBook> {
        let id = file.id
        let novel = novel
        let site = site
        let downloader = downloader
        let browser = NovelHub.browserSupport
        let phase: @Sendable (NovelResolveProgress) -> Void = { [weak self] progress in
            Task { @MainActor in self?.update(id, phase: progress) }
        }
        let bytes: @Sendable (NovelBookFileProgress) -> Void = { [weak self] progress in
            Task { @MainActor in self?.update(id, progress) }
        }
        return NovelDownloadFlow(.init(
            run: {
                // A plugin that resolves files gets asked right before each download, never cached.
                let plugin = try? await app.novels.plugin(sourceID: novel.sourceID)
                var resolve: (@Sendable (NovelBookFile) async throws -> NovelBookFile)?
                var effective: (@Sendable (NovelBookFile) -> String)?
                if let plugin {
                    let pluginID = plugin.description.id
                    let declared = plugin.description.site
                    effective = { @Sendable resolvedFile in
                        resolved.set(resolvedFile)
                        return NovelHub.effectiveSite(
                            declared: declared,
                            pluginID: pluginID,
                            known: [novel.url, file.url, resolvedFile.url]
                        )
                    }
                    if plugin.description.resolveBookFile {
                        let path = novel.url
                        resolve = { @Sendable candidate in
                            try await plugin.resolveBookFile(candidate, novelPath: path, progress: phase)
                        }
                    }
                }
                return try await downloader.download(
                    file, site: site, resolve: resolve, effectiveSite: effective,
                    progress: bytes
                )
            },
            hiddenCheck: { url in
                guard let host = url.host(percentEncoded: false) else { return false }
                return await browser.settleCheck(at: url, host: host)
            },
            visibleCheck: { [weak self] url in
                await self?.showCheck(at: url) ?? false
            },
            describe: { error in
                Self.reading(of: error, file: file, resolved: resolved.value, site: site)
            },
            onStep: { [weak self] step in
                Task { @MainActor [weak self] in self?.update(id, step: step) }
            }
        ))
    }

    /// An error as the flow needs it: the text, the address of the check it asks for, whether it is a cancel.
    nonisolated static func reading(
        of error: Error,
        file: NovelBookFile,
        resolved: NovelBookFile?,
        site: String
    ) -> NovelDownloadFlow<NovelDownloadedBook>.Reading {
        if error is CancellationError {
            return .init(text: "", cancelled: true)
        }
        if case NovelBookFileError.cancelled = error {
            return .init(text: "", cancelled: true)
        }
        var failure = NovelFailure(error, site: site)
        if case NovelBookFileError.challenge = error {
            // The file's own address showed the check (the resolved one when the plugin resolved it).
            failure.challenge = URL(string: resolved?.url ?? file.url)
        }
        return .init(text: failure.message, challenge: failure.challenge)
    }

    /// Imports the finished file as a book next to the web novel.
    private func finish(_ book: NovelDownloadedBook, file: NovelBookFile, app: AppModel) async {
        transfers[file.id] = .importing
        // The plugin novel's own details are the fallback for what the file lacks.
        let origin = NovelImporter.Origin(
            sourceID: novel.sourceID,
            url: novel.url + "#file:" + file.url,
            title: novel.title,
            author: novel.author,
            summary: novel.description,
            coverURL: novel.coverURL,
            fileMetadataFirst: true
        )
        do {
            let imported = try await NovelImporter.importDownloaded(
                book.url,
                format: book.format,
                database: app.database,
                books: app.novels.books,
                origin: origin
            )
            // The book is in the library now; a files-only entry gives it its place (docs/NOVELS_PLAN.md, "The book
            // takes the page's place").
            let navigate = try await app.database.novelBookDownloaded(webID: novel.id ?? 0, bookID: imported.novelID)
            transfers[file.id] = .done(novelID: imported.novelID)
            if navigate == .replace {
                replacedBy = imported.novelID
            }
            MediaModeStore.shared.libraryChanged()
        } catch is CancellationError {
            transfers[file.id] = nil
        } catch {
            transfers[file.id] = .failed(NovelFailure(error, site: site))
        }
    }

    // MARK: The visible check window

    /// Asks the sheet for the check window at `url` and waits until it closes: true when the user passed the check
    /// (the browser handed over a cookie the app did not have).
    private func showCheck(at url: URL) async -> Bool {
        guard checkWaiter == nil, let host = url.host(percentEncoded: false) else { return false }
        return await withCheckedContinuation { continuation in
            checkWaiter = (host, continuation)
            pendingCheck = url
        }
    }

    /// The sheet took `pendingCheck` and shows the window.
    func checkShown() {
        pendingCheck = nil
    }

    /// The check window closed (its cookies are already handed to the sources). Resumes the waiting flow; without one,
    /// a failed listing asks again.
    func windowClosed(app: AppModel) {
        if let waiter = checkWaiter {
            checkWaiter = nil
            waiter.continuation.resume(returning: NovelBrowserHosts.shared.hasSolved(host: waiter.host))
        } else if case .failed = listing {
            load(app: app, force: true)
        }
    }

    #if DEBUG
        /// `-uitest-novels-bookfiles-open` shows the sheet with the example plugin's files and no network;
        /// `-uitest-novels-bookfiles-state downloading|importing|done|failed|empty|error` sets how it looks.
        static func debugPreview() -> (files: [NovelBookFile], transfers: [String: Transfer])? {
            let arguments = ProcessInfo.processInfo.arguments
            guard arguments.contains("-uitest-novels-bookfiles-open") else { return nil }
            let state = arguments.firstIndex(of: "-uitest-novels-bookfiles-state")
                .flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil } ?? "list"
            let files = [
                NovelBookFile(
                    url: "https://files.example.org/books/short-tale.epub",
                    format: "epub",
                    name: "A Short Tale.epub",
                    size: 48213
                ),
                NovelBookFile(
                    url: "https://novels.example/files/short-tale.pdf",
                    format: "pdf",
                    name: "short-tale.pdf",
                    size: 5_300_000
                ),
                NovelBookFile(url: "https://files.example.org/books/big.pdf", format: "pdf"),
            ]
            let first = files[0].id
            switch state {
            case "empty": return ([], [:])
            case "downloading": return (files, [first: .downloading(NovelBookFileProgress(bytes: 21000, total: 48213))])
            case "unknown": return (files, [first: .downloading(NovelBookFileProgress(bytes: 3_400_000, total: nil))])
            case "importing": return (files, [first: .importing])
            case "done": return (files, [first: .done(novelID: 0)])
            case "failed":
                let error = NovelBookFileError.webPage(host: "files.example.org", status: 200)
                return (files, [first: .failed(NovelFailure(error))])
            default: return (files, [:])
            }
        }
    #endif

    private func update(_ id: String, _ progress: NovelBookFileProgress) {
        switch transfers[id] {
        case .downloading, .working:
            if let seconds = progress.waitingSeconds {
                // The site's waiting page is counting down: no bytes yet, so no stale byte count.
                transfers[id] = .working(seconds > 0 ? "Waiting for the site… \(seconds)s" : "Waiting for the site…")
            } else {
                transfers[id] = .downloading(progress)
            }
        default: break
        }
    }

    /// The plugin's `reportProgress` while it resolves the file.
    private func update(_ id: String, phase: NovelResolveProgress) {
        if case .working = transfers[id] {
            transfers[id] = .working(phase.text)
        }
    }

    private func update(_ id: String, step: NovelDownloadFlow<NovelDownloadedBook>.Step) {
        guard let text = step.text else {
            if case .working = transfers[id] {
                transfers[id] = .working(NovelResolveProgress(phase: "preparing").text)
            }
            return
        }
        switch transfers[id] {
        case .working, .downloading: transfers[id] = .working(text)
        default: break
        }
    }

    /// Stops the running download; nothing is kept (the downloader removes its temporary file). Works while the
    /// plugin resolves the file, while a check waits and while the bytes flow; no restart follows.
    func cancel() {
        running?.flow.cancel()
        running?.task.cancel()
        if let waiter = checkWaiter {
            checkWaiter = nil
            pendingCheck = nil
            waiter.continuation.resume(returning: false)
        }
    }
}

struct NovelBookFilesSheet: View {
    @State private var model: NovelBookFilesModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.navigate) private var navigate
    @State private var webPage: WebPage?

    /// Called with the book that took the novel's place; the sheet is already closing.
    private let onReplaced: (Int64) -> Void

    init(novel: NovelRecord, readWhenDone: Bool = false, onReplaced: @escaping (Int64) -> Void = { _ in }) {
        _model = State(initialValue: NovelBookFilesModel(novel: novel, readWhenDone: readWhenDone))
        self.onReplaced = onReplaced
    }

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .themedBackground()
                .navigationTitle("Book files")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
        }
        .presentationDetents([.medium, .large])
        .onAppear { model.load(app: app) }
        .onChange(of: model.pendingCheck) { _, url in
            guard let url else { return }
            webPage = WebPage(url: url)
            model.checkShown()
        }
        .onDisappear { model.stop() }
        .onChange(of: model.replacedBy) { _, book in
            // The novel left the library for the book: its page gives way to the book's.
            guard let book else { return }
            dismiss()
            onReplaced(book)
        }
        .onChange(of: model.transfers) { _, transfers in
            // Download & read: the book is ready, open it (unless it took the novel's place: the page shows it).
            guard model.readWhenDone, model.replacedBy == nil else { return }
            for case let .done(novelID) in transfers.values {
                dismiss()
                navigate(.novel(id: novelID))
                return
            }
        }
        .webViewSheet(page: $webPage) { model.windowClosed(app: app) }
    }

    @ViewBuilder
    private var content: some View {
        switch model.listing {
        case .loading:
            ProgressView("Asking the source…")
        case let .failed(failure):
            ContentUnavailableView {
                Label("Couldn't load the files", systemImage: "exclamationmark.triangle")
            } description: {
                Text(failure.message)
            } actions: {
                if let url = failure.challenge {
                    Button("Open in web view") { webPage = WebPage(url: url) }
                }
                Button("Try again") { model.load(app: app, force: true) }
            }
        case let .ready(files) where files.isEmpty:
            ContentUnavailableView(
                "No book files",
                systemImage: "books.vertical",
                description: Text("This source has no book files for this novel.")
            )
        case let .ready(files):
            List(files) { file in
                row(file)
                    .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    private func row(_ file: NovelBookFile) -> some View {
        let transfer = model.transfers[file.id]
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Text(file.formatLabel)
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.novelsAccent, in: Capsule())
                    .foregroundStyle(Color.novelsOnAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.displayName).font(.body).lineLimit(2)
                    if let size = file.size {
                        Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                            .font(.caption)
                            .foregroundStyle(Color.novelsMuted)
                    }
                }
                Spacer(minLength: 8)
                action(file, transfer)
            }
            progress(transfer)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func action(_ file: NovelBookFile, _ transfer: NovelBookFilesModel.Transfer?) -> some View {
        switch transfer {
        case nil, .failed:
            Button {
                model.download(file, app: app)
            } label: {
                Image(systemName: transfer == nil ? "arrow.down.circle" : "arrow.clockwise")
                    .font(.title2)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.novelsAccentText)
            .disabled(model.busy)
            .accessibilityLabel(transfer == nil ? "Download \(file.displayName)" : "Try \(file.displayName) again")
        case .working, .downloading:
            Button("Cancel", role: .cancel) { model.cancel() }
                .buttonStyle(.bordered)
        case .importing:
            ProgressView()
        case let .done(novelID):
            Button("Open") {
                dismiss()
                navigate(.novel(id: novelID))
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.novelsAccent)
            .foregroundStyle(Color.novelsOnAccent)
        }
    }

    @ViewBuilder
    private func progress(_ transfer: NovelBookFilesModel.Transfer?) -> some View {
        switch transfer {
        case let .working(text):
            HStack {
                ProgressView().controlSize(.small)
                Text(text).font(.caption).foregroundStyle(Color.novelsMuted)
            }
        case let .downloading(value):
            if let fraction = value.fraction {
                ProgressView(value: fraction).tint(Color.novelsAccent)
            } else {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(ByteCountFormatter.string(fromByteCount: value.bytes, countStyle: .file))
                        .font(.caption)
                        .foregroundStyle(Color.novelsMuted)
                }
            }
        case .importing:
            Text("Adding to your library…").font(.caption).foregroundStyle(Color.novelsMuted)
        case let .failed(failure):
            VStack(alignment: .leading, spacing: 4) {
                Text(failure.message).font(.caption).foregroundStyle(Color.novelsError)
                if let url = failure.challenge {
                    Button("Open check") { webPage = WebPage(url: url) }
                        .font(.caption.weight(.semibold))
                        .frame(minHeight: 44)
                }
            }
        case .done:
            Label("Added to your library", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(Color.novelsMuted)
        case nil:
            EmptyView()
        }
    }
}

/// The file the plugin resolved to, kept for the failed address and the site (written and read from other threads).
final class ResolvedFile: @unchecked Sendable {
    private let lock = NSLock()
    private var file: NovelBookFile?

    var value: NovelBookFile? {
        lock.withLock { file }
    }

    func set(_ file: NovelBookFile) {
        lock.withLock { self.file = file }
    }
}
