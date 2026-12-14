import Foundation
import MangaData
import MediaCore
import MediaRuntime
import Observation

/// The media extensions on the TV (the same `MediaSourceManager` iOS runs), loaded from the database: installed
/// sources, which of them need a phone, and their hosts. Sources live in Caches with the library, like everything
/// else on tvOS. A source that answers with a Cloudflare or captcha challenge needs a WebView, which tvOS doesn't
/// have: it is marked "Needs a phone" and left out of Play.
@MainActor
@Observable
final class TVMedia {
    struct Source: Identifiable, Hashable {
        let id: Int64
        let name: String
        let lang: String
        let types: [String]
        var needsPhone: Bool
        /// Switched off on this TV: kept installed, left out of Play.
        var disabled = false

        func serves(anime: Bool) -> Bool {
            let lowered = Set(types.map { $0.lowercased() })
            if anime {
                return lowered.isEmpty || lowered.contains("anime")
            }
            return !lowered.isDisjoint(with: ["tv", "movie", "movies", "series"])
        }
    }

    private(set) var sources: [Source] = []
    private(set) var started = false
    @ObservationIgnored let manager: MediaSourceManager
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var startTask: Task<Void, Never>?
    private static let phoneKey = "tv_sources_need_phone"
    private static let disabledKey = "tv_sources_disabled"

    init(database: AppDatabase) {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Yorin/MediaSources", isDirectory: true)
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("MediaSources")
        manager = MediaSourceManager(directory: folder, store: database)
    }

    private var phoneOnly: Set<Int64> {
        Set((defaults.array(forKey: Self.phoneKey) as? [NSNumber] ?? []).map(\.int64Value))
    }

    private var disabledIDs: Set<Int64> {
        Set((defaults.array(forKey: Self.disabledKey) as? [NSNumber] ?? []).map(\.int64Value))
    }

    func start() async {
        if let startTask {
            return await startTask.value
        }
        let task = Task { @MainActor in
            await manager.loadInstalled()
            await refresh()
            started = true
        }
        startTask = task
        await task.value
    }

    func refresh() async {
        #if DEBUG
            if TVSeed.sourcesSeeded {
                sources = TVSeed.fakeSources
                return
            }
        #endif
        let phone = phoneOnly
        let off = disabledIDs
        sources = await manager.installedSources().map {
            Source(
                id: $0.id,
                name: $0.entry.name,
                lang: $0.entry.lang,
                types: $0.entry.types,
                needsPhone: phone.contains($0.id),
                disabled: off.contains($0.id)
            )
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func host(for id: Int64) async -> MediaSourceHost? {
        await manager.host(for: id)
    }

    func source(id: Int64) -> Source? {
        sources.first { $0.id == id }
    }

    /// Sources Play may use for anime or for movies and shows.
    func playable(anime: Bool) -> [Source] {
        sources.filter { !$0.needsPhone && !$0.disabled && $0.serves(anime: anime) }
    }

    func markNeedsPhone(_ id: Int64) {
        var all = phoneOnly
        all.insert(id)
        defaults.set(all.map { NSNumber(value: $0) }, forKey: Self.phoneKey)
        if let index = sources.firstIndex(where: { $0.id == id }) {
            sources[index].needsPhone = true
        }
    }

    func setEnabled(_ id: Int64, _ enabled: Bool) {
        var off = disabledIDs
        if enabled {
            off.remove(id)
        } else {
            off.insert(id)
        }
        defaults.set(off.map { NSNumber(value: $0) }, forKey: Self.disabledKey)
        if let index = sources.firstIndex(where: { $0.id == id }) {
            sources[index].disabled = !enabled
        }
    }

    /// Uninstalls the source (its script and settings); library titles that came from it stay.
    func uninstall(_ id: Int64) async throws {
        try await manager.uninstall(id)
        setEnabled(id, true)
        var phone = phoneOnly
        phone.remove(id)
        defaults.set(phone.map { NSNumber(value: $0) }, forKey: Self.phoneKey)
        await refresh()
    }
}
