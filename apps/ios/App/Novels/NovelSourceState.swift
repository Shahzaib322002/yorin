import Foundation
import Observation
import WebKit

/// What the Novels screens remember about a source on this device: whether its site last asked for a check, and
/// whether it is hidden from Browse. Kept in UserDefaults, per source ID.
@MainActor
@Observable
final class NovelSourceState {
    static let shared = NovelSourceState()

    private static let checkKey = "novels.sourceChecks"
    private static let hiddenKey = "novels.hiddenSources"

    /// Source ID to the address of the check page the site last sent.
    private(set) var checks: [Int64: URL]
    private(set) var hidden: Set<Int64>

    private init() {
        let stored = UserDefaults.standard.dictionary(forKey: Self.checkKey) as? [String: String] ?? [:]
        checks = Dictionary(uniqueKeysWithValues: stored.compactMap { key, value in
            guard let id = Int64(key), let url = URL(string: value) else { return nil }
            return (id, url)
        })
        hidden = Set((UserDefaults.standard.array(forKey: Self.hiddenKey) as? [NSNumber] ?? []).map(\.int64Value))
    }

    func needsCheck(_ sourceID: Int64) -> URL? {
        checks[sourceID]
    }

    /// A load of the source hit a check page (`url`), or went through (nil).
    func record(check url: URL?, sourceID: Int64) {
        guard checks[sourceID] != url else { return }
        checks[sourceID] = url
        UserDefaults.standard.set(
            Dictionary(uniqueKeysWithValues: checks.map { (String($0.key), $0.value.absoluteString) }),
            forKey: Self.checkKey
        )
    }

    func isShownInBrowse(_ sourceID: Int64) -> Bool {
        !hidden.contains(sourceID)
    }

    func setShownInBrowse(_ shown: Bool, sourceID: Int64) {
        if shown {
            hidden.remove(sourceID)
        } else {
            hidden.insert(sourceID)
        }
        UserDefaults.standard.set(hidden.map { NSNumber(value: $0) }, forKey: Self.hiddenKey)
    }

    /// Removes the cookies the site (and its subdomains) set in the web views.
    static func clearCookies(forSite site: String) async {
        guard let host = URL(string: site)?.host(percentEncoded: false)?.lowercased() else { return }
        let root = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let store = WKWebsiteDataStore.default()
        let records = await store.dataRecords(ofTypes: [WKWebsiteDataTypeCookies])
        let mine = records.filter { $0.displayName.lowercased().hasSuffix(root) }
        await store.removeData(ofTypes: [WKWebsiteDataTypeCookies], for: mine)
    }
}
