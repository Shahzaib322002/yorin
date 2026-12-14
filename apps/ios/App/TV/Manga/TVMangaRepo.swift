import AixRuntime
import ExtensionRuntime
import Foundation
import Observation
import SourceRuntime

/// What a manga repository address holds: a JavaScript extension index, or an Aidoku source list.
enum TVMangaIndex {
    case javaScript([ExtensionInfo])
    case aidoku(AixSourceList)

    var count: Int {
        switch self {
        case let .javaScript(list): list.count
        case let .aidoku(list): list.sources.count
        }
    }

    var kindName: String {
        switch self {
        case .javaScript: "JavaScript extensions"
        case .aidoku: "Aidoku sources"
        }
    }
}

extension TVMangaHub {
    /// Fetches an address and works out which kind of index it is.
    func fetchIndex(_ url: URL, reload: Bool = false) async throws -> TVMangaIndex {
        var request = URLRequest(url: url)
        if reload {
            request.cachePolicy = .reloadIgnoringLocalCacheData
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
            throw HTTPError.status(http.statusCode, url: url)
        }
        if AixSourceList.isAidokuList(data) {
            return try .aidoku(AixSourceList(data: data, url: url))
        }
        do {
            return try .javaScript(JSONDecoder().decode([ExtensionInfo].self, from: data))
        } catch {
            throw TVMangaRepoError.notARepository
        }
    }

    /// Checks an address typed on the TV: a web address that answers with an index.
    func normalizedRepository(_ text: String) -> URL? {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if !value.contains("://") {
            value = "https://" + value
        }
        guard let url = URL(string: value), let scheme = url.scheme, ["http", "https"].contains(scheme),
              url.host?.isEmpty == false else { return nil }
        return url
    }

    func addRepository(_ url: URL) {
        let text = url.absoluteString
        guard !repositories.contains(text) else { return }
        repositories += [text]
    }

    func removeRepository(_ text: String) {
        repositories = repositories.filter { $0 != text }
    }
}

enum TVMangaRepoError: LocalizedError {
    case notARepository

    var errorDescription: String? {
        "That address is not a manga repository. It should answer with an extension index or an Aidoku source list."
    }
}

/// A source a repository offers, and where it stands on this TV.
struct TVMangaOffer: Identifiable {
    enum State {
        case available, installed, update
    }

    enum Kind {
        case javaScript(ExtensionInfo)
        case aidoku(AixSourceList.Entry)
    }

    let id: String
    let name: String
    let detail: String
    let nsfw: Bool
    var state: State
    let kind: Kind
}

/// One repository's sources, with what is installed.
@MainActor
@Observable
final class TVMangaRepoModel {
    private(set) var phase = TVLoad<[TVMangaOffer]>.loading
    private(set) var busy: Set<String> = []
    var notice: String?

    func load(url: URL, hub: TVMangaHub) async {
        phase = .loading
        #if DEBUG
            if TVSeed.enabled, TVMangaSeed.active {
                do {
                    try await TVSeed.gate()
                } catch {
                    phase = .failed("Couldn't reach this repository.")
                    return
                }
                phase = .ready(TVMangaSeed.offers)
                return
            }
        #endif
        do {
            let index = try await hub.fetchIndex(url, reload: true)
            phase = try await .ready(offers(index, url: url, hub: hub))
        } catch {
            phase = .failed(TVPlayerModel.text(error))
        }
    }

    private func offers(_ index: TVMangaIndex, url: URL, hub: TVMangaHub) async throws -> [TVMangaOffer] {
        switch index {
        case let .javaScript(list):
            let installed = await Dictionary(
                uniqueKeysWithValues: hub.extensions.installedExtensions().map { ($0.info.pkg, $0.info.versionCode) }
            )
            return list.map { info in
                var state = TVMangaOffer.State.available
                if let version = installed[info.pkg] {
                    state = info.versionCode > version ? .update : .installed
                }
                return TVMangaOffer(
                    id: info.pkg,
                    name: info.name,
                    detail: ["v\(info.versionName)", Self.languageName(info.lang)].joined(separator: "  ·  "),
                    nsfw: info.nsfw,
                    state: state,
                    kind: .javaScript(info)
                )
            }
        case let .aidoku(list):
            let installed = await Dictionary(
                uniqueKeysWithValues: hub.aidoku.installedSources().map { ($0.entry.id, $0.entry.version) }
            )
            return list.sources.map { entry in
                var state = TVMangaOffer.State.available
                if let version = installed[entry.id] {
                    state = entry.version > version ? .update : .installed
                }
                return TVMangaOffer(
                    id: entry.id,
                    name: entry.name,
                    detail: ["v\(entry.version)", Self.languageName(entry.lang)].joined(separator: "  ·  "),
                    nsfw: entry.isNSFW,
                    state: state,
                    kind: .aidoku(entry)
                )
            }
        }
    }

    static func languageName(_ code: String) -> String {
        code == "all" || code == "multi" ? "Multi" : (Locale.current.localizedString(forLanguageCode: code) ?? code)
    }

    func install(_ offer: TVMangaOffer, url: URL, hub: TVMangaHub) async {
        busy.insert(offer.id)
        defer { busy.remove(offer.id) }
        do {
            switch offer.kind {
            case let .javaScript(info):
                try await hub.extensions.install(info, from: url)
            case let .aidoku(entry):
                try await hub.aidoku.install(entry, from: url)
            }
            await hub.refresh()
            set(offer.id, .installed)
        } catch {
            notice = "Couldn't install \(offer.name). \(TVPlayerModel.text(error))"
        }
    }

    func remove(_ offer: TVMangaOffer, hub: TVMangaHub) async {
        do {
            switch offer.kind {
            case let .javaScript(info):
                try await hub.extensions.uninstall(pkg: info.pkg)
            case let .aidoku(entry):
                try await hub.aidoku.uninstall(id: entry.id)
            }
            await hub.refresh()
            set(offer.id, .available)
        } catch {
            notice = "Couldn't remove \(offer.name). \(TVPlayerModel.text(error))"
        }
    }

    private func set(_ id: String, _ state: TVMangaOffer.State) {
        guard case var .ready(list) = phase, let index = list.firstIndex(where: { $0.id == id }) else { return }
        list[index].state = state
        phase = .ready(list)
    }
}
