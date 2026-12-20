import Foundation
import MangaData
import MediaCore
import Observation

/// Settings › Library › "Import from Stremio" (`docs/stremio-import.md`): link code, read the library once, preview,
/// import in the background, result. Read-only on Stremio's side; merging never loses anything (`StremioImportRules`).
@MainActor
@Observable
final class StremioImporter {
    static let shared = StremioImporter()

    enum Phase: Equatable {
        case idle
        /// Showing the code; `waiting` until the user confirms on stremio.com.
        case linking(StremioLinkCode)
        case loading
        case preview
        case importing(done: Int, total: Int)
        case finished
        case failed(String, signInAgain: Bool)
    }

    struct Preview: Equatable {
        var email = ""
        var movies = 0
        var shows = 0
        var anime = 0
        var inProgress = 0
        var episodesWatched = 0
        var cantPlace = 0
        var libraryCount = 0
        var addons = 0
    }

    struct Result: Equatable {
        var added = 0
        var alreadyThere = 0
        var episodesWatched = 0
        var resumePoints = 0
        var addonsAdded = 0
        var addonsSkipped = 0
        var skippedTitles: [String] = []
    }

    private(set) var phase: Phase = .idle
    private(set) var preview = Preview()
    private(set) var result = Result()
    private(set) var current = ""
    var importLibrary = true
    var importProgress = true
    var importAddons = true

    @ObservationIgnored private var fetched: [StremioFetchedItem] = []
    @ObservationIgnored private var collection: StremioRawJSON?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored let account: StremioAccount
    @ObservationIgnored private let makeAPI: @Sendable () -> any StremioAccountAPI

    init(
        account: StremioAccount = .shared,
        api: @escaping @Sendable () -> any StremioAccountAPI = {
            StremioAccountClient(http: URLSessionMediaHTTP(session: TrackerHTTP.session))
        }
    ) {
        self.account = account
        makeAPI = api
    }

    var isRunning: Bool {
        switch phase {
        case .linking, .loading, .importing: true
        default: false
        }
    }

    var isImporting: Bool {
        if case .importing = phase {
            return true
        }
        return false
    }

    var showsSheet: Bool {
        get { phase != .idle && !dismissed }
        set { dismissed = !newValue }
    }

    private(set) var dismissed = false

    // MARK: Flow

    /// The settings row: sign in when there is no session, else read the library again.
    func begin(app: AppModel) {
        guard !isImporting else { return }
        dismissed = false
        task?.cancel()
        if account.isConnected {
            loadPreview(app: app)
        } else {
            startLinking(app: app)
        }
    }

    func startLinking(app: AppModel) {
        dismissed = false
        task?.cancel()
        let api = makeAPI()
        task = Task {
            do {
                let link = try await api.createLink()
                phase = .linking(link)
                let key = try await StremioLinking.waitForKey(api, code: link.code)
                let email = await (try? api.email(authKey: key)) ?? ""
                account.connect(authKey: key, email: email)
                phase = .loading
                try await read(api, authKey: key, email: email, app: app)
            } catch is CancellationError {
                return
            } catch {
                fail(error)
            }
        }
    }

    func loadPreview(app: AppModel) {
        guard let key = account.authKey else { return startLinking(app: app) }
        task?.cancel()
        phase = .loading
        let api = makeAPI()
        task = Task {
            do {
                var email = account.email ?? ""
                if email.isEmpty {
                    email = await (try? api.email(authKey: key)) ?? ""
                }
                try await read(api, authKey: key, email: email, app: app)
            } catch is CancellationError {
                return
            } catch {
                fail(error)
            }
        }
    }

    private func read(_ api: any StremioAccountAPI, authKey: String, email: String, app: AppModel? = nil) async throws {
        let items = try await api.libraryItems(authKey: authKey, since: account.lastMtime)
        let collection = try? await api.addonCollection(authKey: authKey)
        try Task.checkCancellation()
        fetched = items
        self.collection = collection
        var next = Preview(email: email)
        let summary = StremioImportRules.Summary(items.map(\.item))
        next.movies = summary.kinds[.movie] ?? 0
        next.shows = summary.kinds[.series] ?? 0
        next.anime = summary.kinds[.anime] ?? 0
        next.inProgress = summary.inProgress
        next.libraryCount = summary.library
        next.cantPlace = Self.cantPlace(summary)
        next.episodesWatched = items.reduce(0) { total, fetched in
            guard let field = fetched.item.entry?.watchedField else { return total }
            return total + (StremioImportRules.watchedCount(field) ?? 0)
        }
        if let collection, let app {
            next.addons = await plan(collection, app: app).add.count
        } else if let collection {
            next.addons = StremioImportRules.addons(
                collection: collection.value as? [String: Any] ?? [:], installed: []
            ).add.count
        }
        preview = next
        phase = .preview
    }

    /// Titles Stremio has that Yorin can't place: an id it doesn't know, or a type it has no place for.
    nonisolated static func cantPlace(_ summary: StremioImportRules.Summary) -> Int {
        (summary.skipped[.unknownId] ?? 0) + (summary.skipped[.unsupportedType] ?? 0)
            + (summary.skipped[.malformed] ?? 0)
    }

    func cancel() {
        task?.cancel()
        task = nil
        if case .importing = phase {
            phase = .finished
        } else {
            phase = .idle
        }
    }

    /// Closes the sheet; an import goes on in the background.
    func dismiss() {
        if isImporting {
            dismissed = true
        } else {
            reset()
        }
    }

    func reset() {
        task?.cancel()
        task = nil
        phase = .idle
        dismissed = false
        fetched = []
        collection = nil
    }

    /// Ends the session on Stremio and deletes the key. What was imported stays.
    func disconnect() {
        let key = account.authKey
        reset()
        account.forget()
        if let key {
            let api = makeAPI()
            Task { await api.logout(authKey: key) }
        }
    }

    private func fail(_ error: any Error) {
        let again = if case StremioAccountError.sessionEnded = error {
            true
        } else {
            false
        }
        phase = .failed(error.localizedDescription, signInAgain: again)
    }

    func retry(app: AppModel) {
        if case .failed(_, signInAgain: true) = phase {
            account.forget()
        }
        begin(app: app)
    }

    // MARK: Import

    func start(app: AppModel) {
        guard phase == .preview else { return }
        let items = fetched
        let collection = collection
        let options = StremioImportRules.Options(library: importLibrary, progress: importProgress)
        let addons = importAddons
        result = Result()
        phase = .importing(done: 0, total: items.count)
        task = Task {
            await run(items, collection: collection, options: options, addons: addons, app: app)
        }
    }

    private func run(
        _ items: [StremioFetchedItem], collection: StremioRawJSON?,
        options: StremioImportRules.Options, addons: Bool, app: AppModel
    ) async {
        var output = Result()
        let worker = StremioImportWorker(app: app, options: options)
        if options.library || options.progress {
            for (index, item) in items.enumerated() {
                guard !Task.isCancelled else { break }
                phase = .importing(done: index, total: items.count)
                current = item.name ?? ""
                await worker.apply(item, into: &output)
            }
        }
        if addons, let collection, !Task.isCancelled {
            current = "Add-ons"
            let plan = await plan(collection, app: app)
            output.addonsAdded = await worker.install(plan, from: collection)
            output.addonsSkipped = plan.skip.count + (plan.add.count - output.addonsAdded)
        }
        for item in items {
            if case .skipped = item.item, StremioImporter.isUnplaceable(item.item) {
                output.skippedTitles.append(item.name ?? "Unknown title")
            }
        }
        output.skippedTitles += worker.unmapped
        if !Task.isCancelled {
            account.imported(mtime: StremioImportRules.watermark(
                previous: account.lastMtime, mtimes: items.compactMap(\.mtime)
            ))
        }
        result = output
        phase = .finished
        MediaModeStore.shared.libraryChanged()
    }

    nonisolated static func isUnplaceable(_ item: StremioImportRules.Item) -> Bool {
        switch item {
        case let .skipped(reason): reason == .unknownId || reason == .unsupportedType || reason == .malformed
        default: false
        }
    }

    private func plan(_ collection: StremioRawJSON, app: AppModel) async -> StremioImportRules.AddonPlan {
        await app.media.stremio.start()
        let installed = app.media.stremio.addons.map {
            StremioImportRules.InstalledAddon(url: $0.ref.manifestURL, manifestId: $0.manifest.id)
        }
        return StremioImportRules.addons(collection: collection.value as? [String: Any] ?? [:], installed: installed)
    }

    #if DEBUG
        /// Canned states for screenshots (`-uitest-stremio-demo link|preview|result`); nothing is read or written.
        func demo(_ state: String) {
            dismissed = false
            switch state {
            case "link":
                phase = .linking(StremioLinkCode(code: "4HO4", link: "https://link.stremio.com/?code=4HO4"))
            case "preview":
                preview = Preview(
                    email: "you@example.com", movies: 128, shows: 46, anime: 12, inProgress: 9,
                    episodesWatched: 1204, cantPlace: 3, libraryCount: 186, addons: 7
                )
                phase = .preview
            case "result":
                result = Result(
                    added: 171, alreadyThere: 15, episodesWatched: 1204, resumePoints: 9, addonsAdded: 5,
                    addonsSkipped: 2, skippedTitles: [
                        "Example Title tt0000001",
                        "Example Title tt0000002",
                        "Example Title tt0000003",
                    ]
                )
                phase = .finished
            default:
                break
            }
        }
    #endif
}
