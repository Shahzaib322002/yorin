import AixRuntime
import ExtensionRuntime
import Foundation
import MangaCore
import Observation
import SourceRuntime

/// The installed manga sources of the TV: JavaScript extensions and Aidoku sources, in the same managers iOS uses
/// (kept in Caches, like the library, because tvOS only keeps that folder writable). Repositories are typed in on the
/// TV (`TVMangaRepoView`).
@MainActor
@Observable
final class TVMangaHub {
    struct Entry: Identifiable {
        let id: Int64
        let name: String
        let lang: String
        let source: any Source
        let baseURL: String?
        /// "JavaScript", "Aidoku" and so on.
        let runtime: String
        let nsfw: Bool
        let iconURL: URL?

        var supportsLatest: Bool {
            source.supportsLatest
        }

        /// The language and runtime under the name.
        var detail: String {
            let language = lang == "all" || lang == "multi" ? "Multi"
                : (Locale.current.localizedString(forLanguageCode: lang) ?? lang.uppercased())
            return [language, runtime].joined(separator: "  ·  ")
        }
    }

    let extensions: ExtensionManager
    let aidoku: AixSourceManager
    private(set) var sources: [Entry] = []
    private(set) var started = false
    /// Bumped when a source is installed or removed, for the screens that list them.
    private(set) var revision = 0

    @ObservationIgnored private let defaults = UserDefaults.standard
    static let repositoriesKey = "tv_manga_repositories"

    init(directory: URL = TVMangaHub.defaultDirectory) {
        extensions = ExtensionManager(directory: directory.appendingPathComponent("Extensions", isDirectory: true))
        aidoku = AixSourceManager(directory: directory.appendingPathComponent("Aidoku", isDirectory: true))
    }

    static var defaultDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("Yorin/MangaSources", isDirectory: true)
    }

    /// The repository and Aidoku list addresses the user added, in order.
    var repositories: [String] {
        get { defaults.stringArray(forKey: Self.repositoriesKey) ?? [] }
        set {
            defaults.set(newValue, forKey: Self.repositoriesKey)
            revision += 1
        }
    }

    func start() async {
        guard !started else { return }
        started = true
        #if DEBUG
            if TVSeed.enabled, TVMangaSeed.active {
                sources = TVMangaSeed.entries
                return
            }
        #endif
        await extensions.loadInstalled()
        await aidoku.loadInstalled()
        await refresh()
    }

    /// Reads the installed sources again (after an install or a removal).
    func refresh() async {
        #if DEBUG
            if TVSeed.enabled, TVMangaSeed.active {
                sources = TVMangaSeed.entries
                revision += 1
                return
            }
        #endif
        let javaScript = await extensions.sources().map { source in
            Entry(
                id: source.id, name: source.name, lang: source.lang, source: source, baseURL: source.baseURL,
                runtime: source.runtimeName, nsfw: source.isNSFW, iconURL: source.iconURL
            )
        }
        let aidokuSources = await aidoku.sources().map { source in
            Entry(
                id: source.id, name: source.name, lang: source.lang, source: source, baseURL: source.baseURL,
                runtime: source.runtimeName, nsfw: source.isNSFW, iconURL: source.iconURL
            )
        }
        sources = (javaScript + aidokuSources).sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        revision += 1
    }

    func entry(id: Int64) -> Entry? {
        sources.first { $0.id == id }
    }

    func source(id: Int64) -> (any Source)? {
        entry(id: id)?.source
    }

    /// The site, with a trailing slash: the `Referer` covers and pages are requested with.
    func referer(sourceID: Int64) -> String? {
        entry(id: sourceID)?.baseURL.map { "\($0)/" }
    }
}
