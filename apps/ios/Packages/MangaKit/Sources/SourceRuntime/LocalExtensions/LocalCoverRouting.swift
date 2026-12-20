import Foundation

/// Which on-device extension source fetches a cover: a Mihon extension's client adds the headers its site wants, so
/// its covers go through the host (`image`), like its pages, and not through a plain URLSession. Covers are asked for
/// with the source's site as `Referer` (`AppModel.referer(sourceID:)`), which is the key here.
public final class LocalCoverRouting: @unchecked Sendable {
    public static let shared = LocalCoverRouting()

    private let lock = NSLock()
    private var sources: [String: LocalExtensionSource] = [:]

    public init() {}

    /// Replaces the sources covers can be fetched through.
    public func set(_ list: [LocalExtensionSource]) {
        var map: [String: LocalExtensionSource] = [:]
        for source in list where !source.baseURL.isEmpty {
            map["\(source.baseURL)/"] = source
        }
        lock.withLock { sources = map }
    }

    private func source(for referer: String) -> LocalExtensionSource? {
        lock.withLock { sources[referer] }
    }

    /// The cover's bytes from the extension that asked for them, or nil when `referer` isn't one of its sites or the
    /// host could not fetch it (the caller then tries the plain way).
    public func fetch(_ url: URL, referer: String?) async -> Data? {
        guard let referer, let source = source(for: referer) else { return nil }
        return try? await source.fetchCover(url)
    }
}
