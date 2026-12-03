import Foundation
import MangaData
import MediaRuntime
import Observation

/// What the media Extensions page lists, from `MediaSourceManager.catalog`: updates, installed, and what the repos
/// offer, by language, filtered by a type chip.
@MainActor
@Observable
final class MediaExtensionsModel {
    struct Row: Identifiable, Hashable {
        let entry: MediaRepoEntry
        let installed: Bool
        let hasUpdate: Bool

        var id: Int64 {
            entry.id
        }
    }

    struct LanguageSection: Identifiable, Hashable {
        let lang: String
        let rows: [Row]

        var id: String {
            lang
        }

        var title: String {
            lang == "all" || lang == "multi" ? "Multi" : Locale.current.localizedString(forLanguageCode: lang) ?? lang
        }
    }

    private(set) var rows: [Row] = []
    private(set) var failures: [String] = []
    var loading = false
    var busy: Set<Int64> = []
    var error: String?
    var typeFilter = "all"

    /// The type chips offered: "all" plus each type a listed source declares.
    var types: [String] {
        ["all"] + Set(rows.flatMap { $0.entry.types.map { $0.lowercased() } }).sorted()
    }

    var updates: [Row] {
        filtered.filter(\.hasUpdate)
    }

    var installed: [Row] {
        filtered.filter { $0.installed && !$0.hasUpdate }
    }

    var available: [LanguageSection] {
        Self.sections(filtered.filter { !$0.installed })
    }

    private var filtered: [Row] {
        Self.filter(rows, type: typeFilter)
    }

    nonisolated static func filter(_ rows: [Row], type: String) -> [Row] {
        guard type != "all" else { return rows }
        return rows.filter { row in row.entry.types.contains { $0.lowercased() == type } }
    }

    /// One section per language, English first, then by name; rows by name.
    nonisolated static func sections(_ rows: [Row]) -> [LanguageSection] {
        Dictionary(grouping: rows) { $0.entry.lang.lowercased() }
            .map { lang, rows in
                LanguageSection(lang: lang, rows: rows.sorted {
                    $0.entry.name.localizedCaseInsensitiveCompare($1.entry.name) == .orderedAscending
                })
            }
            .sorted { lhs, rhs in
                if (lhs.lang == "en") != (rhs.lang == "en") {
                    return lhs.lang == "en"
                }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
    }

    func refresh(hub: MediaHub, reload: Bool) async {
        loading = true
        defer { loading = false }
        await hub.start()
        do {
            let catalog = try await hub.manager.catalog(reload: reload)
            let installedIDs = Set(hub.installed.map(\.id))
            var seen = Set<Int64>()
            rows = catalog.available.compactMap { available in
                guard seen.insert(available.id).inserted else { return nil }
                return Row(
                    entry: available.entry,
                    installed: available.installed != nil || installedIDs.contains(available.id),
                    hasUpdate: available.hasUpdate
                )
            }
            failures = catalog.failures.map { "\(AppModel.repositoryLabel($0.repository)): \($0.message)" }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    func install(_ entry: MediaRepoEntry, hub: MediaHub) async {
        busy.insert(entry.id)
        defer { busy.remove(entry.id) }
        do {
            try await hub.manager.install(entry)
            await hub.refresh()
            Haptics.play(.success)
            await refresh(hub: hub, reload: false)
        } catch {
            Haptics.play(.failure)
            self.error = error.localizedDescription
        }
    }

    func uninstall(_ id: Int64, hub: MediaHub) async {
        do {
            try await hub.manager.uninstall(id)
            await hub.refresh()
            Haptics.play(.toggle)
            await refresh(hub: hub, reload: false)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// The Repositories screen's input rules, apart from the network.
enum MediaRepoInput {
    enum Problem: Error, Equatable {
        case empty
        case invalid
        case duplicate
    }

    /// A pasted address as a repo URL: trimmed, `https://` added when there is no scheme, http(s) only, with a host.
    static func normalize(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let url = URL(string: withScheme),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host, host.contains(".") else { return nil }
        return url
    }

    static func validate(_ text: String, existing: [String]) -> Result<URL, Problem> {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .failure(.empty)
        }
        guard let url = normalize(text) else {
            return .failure(.invalid)
        }
        let key = comparable(url.absoluteString)
        if existing.contains(where: { comparable($0) == key }) {
            return .failure(.duplicate)
        }
        return .success(url)
    }

    static func message(_ problem: Problem) -> String {
        switch problem {
        case .empty: "Paste a repo address."
        case .invalid: "That doesn't look like a web address."
        case .duplicate: "That repo is already added."
        }
    }

    /// "Shiori" / "Zangetsu" for a repo row.
    static func formatLabel(_ kind: String) -> String {
        kind == MediaRepoFormat.zangetsu.rawValue ? "Zangetsu format · unverified" : "Shiori · verified"
    }

    private static func comparable(_ text: String) -> String {
        var value = text.lowercased()
        while value.hasSuffix("/") {
            value.removeLast()
        }
        return value.replacingOccurrences(of: "http://", with: "https://")
    }
}
