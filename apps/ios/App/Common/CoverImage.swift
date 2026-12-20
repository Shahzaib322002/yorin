import SourceRuntime
import SwiftUI
import UIKit

/// Loads and caches cover images: decoded images in memory, responses on disk (URLCache), and
/// one download per URL at a time. Covers are requested with the source's site as `Referer`,
/// which many sites require, as J2K's cover fetcher does through the source's headers.
actor ImageLoader {
    static let shared = ImageLoader()

    private let memory = NSCache<NSString, UIImage>()
    private let session: URLSession
    private var inFlight: [String: Task<UIImage, Error>] = [:]

    init() {
        memory.countLimit = 300
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(
            memoryCapacity: 20 * 1024 * 1024,
            // Settings → Watching → Downloads and storage → Image cache (applies after a restart).
            diskCapacity: MediaDownloadSettings.storedImageCacheMB() * 1024 * 1024,
            directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
                .appendingPathComponent("covers")
        )
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        session = URLSession(configuration: configuration)
    }

    /// Empties the memory and disk caches (Advanced → Clear cover cache).
    func clear() {
        memory.removeAllObjects()
        session.configuration.urlCache?.removeAllCachedResponses()
    }

    func cachedImage(for url: String) -> UIImage? {
        memory.object(forKey: url as NSString)
    }

    /// Drops one image from memory, after the file behind it changed (a custom cover).
    func forget(_ url: String) {
        memory.removeObject(forKey: url as NSString)
    }

    /// - Parameter guarded: for addresses a novel plugin chose: local and private addresses are refused, on the URL
    ///   and on every redirect (`NetworkGuard`).
    func image(for url: String, referer: String?, guarded: Bool = false) async throws -> UIImage {
        if let cached = memory.object(forKey: url as NSString) {
            return cached
        }
        if let running = inFlight[url] {
            return try await running.value
        }
        let task = Task { [session] in
            // Local covers are stored relative to the local folder (see `LocalCoverPath`).
            guard let target = LocalCoverPath.fileURL(for: url) ?? URL(string: url) else { throw URLError(.badURL) }
            let data = try await Self.data(for: target, referer: referer, session: session, guarded: guarded)
            guard let image = UIImage(data: data)?.preparingForDisplay() ?? UIImage(data: data) else {
                throw URLError(.cannotDecodeContentData)
            }
            return image
        }
        inFlight[url] = task
        defer { inFlight[url] = nil }
        let image = try await task.value
        memory.setObject(image, forKey: url as NSString)
        return image
    }
}

extension ImageLoader {
    /// The image bytes: read from disk for `file:` URLs (saved extension icons, local manga),
    /// else downloaded. With `.returnCacheDataElseLoad`, URLCache would serve a cached error
    /// (a 404 from before a file existed) forever, so a failed answer is dropped from the cache
    /// and asked for again once, from the server.
    nonisolated static func data(
        for url: URL,
        referer: String?,
        session: URLSession,
        browser: ImageBrowserAccess = .live,
        guarded: Bool = false
    ) async throws -> Data {
        let networkGuard = guarded ? NetworkGuard() : nil
        if let networkGuard, !url.isFileURL {
            try await networkGuard.check(url)
        }
        if url.isFileURL {
            // Without the query a custom cover's URL carries to tell versions apart.
            return try Data(contentsOf: URL(fileURLWithPath: url.path))
        }
        // Covers of a Mihon extension on this iPhone: through its own client (headers, interceptors).
        if let data = await LocalCoverRouting.shared.fetch(url, referer: referer) {
            return data
        }
        let host = url.host ?? ""
        // A host only the in-app browser gets through to (see `HTTPClient`): ask from there.
        if browser.startsInBrowser(host: host), let data = try? await browser.fetch(url, referer: referer) {
            return data
        }
        var request = URLRequest(url: url)
        if guarded {
            // Plugin covers: a slow site gives way to the catalog cover instead of waiting a minute.
            request.timeoutInterval = min(request.timeoutInterval, 15)
        }
        if let referer {
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }
        // Covers on the user's Suwayomi server carry its Basic auth header.
        if let authorization = SuwayomiImageAuth.shared.header(for: url.absoluteString) {
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
        }
        // The browser's User-Agent goes with the clearance cookie copied from it.
        if let userAgent = browser.userAgents?.userAgent(forHost: host) {
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        }
        let (data, response) = try await send(request, session: session, networkGuard: networkGuard)
        if isSuccess(response) {
            return data
        }
        session.configuration.urlCache?.removeCachedResponse(for: request)
        if let http = response as? HTTPURLResponse, CloudflareChallenge.isChallenge(http),
           browser.retriesInBrowser(host: host) {
            let data = try await browser.fetch(url, referer: referer)
            browser.routing?.route(host)
            return data
        }
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (fresh, freshResponse) = try await send(request, session: session, networkGuard: networkGuard)
        guard isSuccess(freshResponse) else {
            session.configuration.urlCache?.removeCachedResponse(for: request)
            throw URLError(.badServerResponse)
        }
        return fresh
    }

    /// `session.data`, with every redirect hop checked when a guard is given.
    private nonisolated static func send(
        _ request: URLRequest,
        session: URLSession,
        networkGuard: NetworkGuard?
    ) async throws -> (Data, URLResponse) {
        guard let networkGuard else { return try await session.data(for: request) }
        let delegate = GuardedRedirectDelegate(networkGuard: networkGuard)
        do {
            let result = try await session.data(for: request, delegate: delegate)
            if let refused = delegate.refusal {
                throw refused
            }
            return result
        } catch {
            throw delegate.refusal ?? error
        }
    }

    private nonisolated static func isSuccess(_ response: URLResponse) -> Bool {
        guard let http = response as? HTTPURLResponse else { return true }
        return (200 ..< 300).contains(http.statusCode)
    }
}

/// The in-app browser, for images on hosts that only it gets through to (a Cloudflare check
/// passed in the WebView whose copied cookies do not work outside it).
struct ImageBrowserAccess: Sendable {
    var transport: (any BrowserTransport)?
    var routing: BrowserRouting?
    var userAgents: WebViewUserAgents?

    static let live = ImageBrowserAccess(
        transport: WebViewBrowserTransport.shared,
        routing: .shared,
        userAgents: .shared
    )

    func startsInBrowser(host: String) -> Bool {
        BrowserRoute.startsInBrowser(host: host, routing: routing, hasTransport: transport != nil)
    }

    func retriesInBrowser(host: String) -> Bool {
        BrowserRoute.retriesInBrowser(host: host, userAgents: userAgents, hasTransport: transport != nil)
    }

    /// The image from the browser, asked from its own origin (no CORS needed there).
    func fetch(_ url: URL, referer: String?) async throws -> Data {
        guard let transport else { throw URLError(.userAuthenticationRequired) }
        let response = try await transport.send(BrowserRequest(
            url: url,
            headers: ["Accept": "image/avif,image/webp,image/*,*/*;q=0.8"],
            origins: BrowserRoute.origin(of: url).map { [$0] } ?? [],
            referrer: referer,
            userAgent: url.host.flatMap { userAgents?.userAgent(forHost: $0) }
        ))
        guard (200 ..< 300).contains(response.status) else { throw URLError(.badServerResponse) }
        return response.body
    }
}

/// A manga cover, 2:3 like J2K's, with a placeholder while loading or when there is none.
struct CoverImage: View {
    let url: String?
    var referer: String?
    var cornerRadius: CGFloat = 6
    /// The address came from a novel plugin: never fetched from the local network.
    var guarded = false
    /// Called when the image could not be loaded (a caller may fall back to another cover).
    var onFailure: (() -> Void)?
    /// Called when the image has loaded.
    var onSuccess: (() -> Void)?

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Color(hex: 0x888888).opacity(0.12)
            .aspectRatio(2 / 3, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else if failed || url == nil {
                    Image(systemName: "photo")
                        .foregroundStyle(.secondary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .task(id: url) {
                guard let url else { return }
                if let cached = await ImageLoader.shared.cachedImage(for: url) {
                    image = cached
                    onSuccess?()
                    return
                }
                do {
                    image = try await ImageLoader.shared.image(for: url, referer: referer, guarded: guarded)
                    failed = false
                    onSuccess?()
                } catch {
                    failed = true
                    onFailure?()
                }
            }
    }
}
