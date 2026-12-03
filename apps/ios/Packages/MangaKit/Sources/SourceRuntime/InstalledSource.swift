import Foundation
import MangaCore

/// A source installed from a repository or source list: a JavaScript extension (`JSSource`) or
/// an Aidoku package (`AixSource`). What the app shows and configures beyond `Source`.
public protocol InstalledSource: ConfigurableSource {
    /// The site, without a trailing slash: covers' `Referer` and "Open in browser".
    var baseURL: String { get }
    /// The icon saved on install, else the repository's copy; nil when there is none.
    var iconURL: URL? { get }
    /// Where the source's settings are stored.
    var preferences: SourcePreferences { get }
    /// The source is mostly adult content.
    var isNSFW: Bool { get }
    /// Which runtime the source runs on, for display ("JavaScript", "Aidoku").
    var runtimeName: String { get }
    /// The source's filters in their default state. May need the source's runtime, so it is async;
    /// `filterList()` stays empty for such sources.
    func loadFilterList() async throws -> [Filter]
}

public extension InstalledSource {
    var isNSFW: Bool {
        false
    }
}
