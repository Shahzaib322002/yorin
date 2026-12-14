import CryptoKit
import Foundation
import ImageIO

/// The one poster pipeline of the TV app: ImageIO thumbnails decoded at the card's pixel size off the main actor, a
/// memory `NSCache` in front of a purgeable disk cache in Caches, requests for the same image coalesced, and a
/// request dropped when nobody waits for it any more (a card scrolled away).
actor TVImagePipeline {
    static let shared = TVImagePipeline()

    /// A decoded image sized for its card.
    final class Decoded: @unchecked Sendable {
        let image: CGImage
        init(_ image: CGImage) {
            self.image = image
        }
    }

    private struct Flight {
        var task: Task<Decoded?, Never>
        var waiters: Int
    }

    private nonisolated(unsafe) static let memory: NSCache<NSString, Decoded> = {
        let cache = NSCache<NSString, Decoded>()
        cache.totalCostLimit = 192 * 1024 * 1024
        cache.countLimit = 400
        return cache
    }()

    private let session: URLSession
    private let directory: URL
    private var flights: [String: Flight] = [:]

    init(session: URLSession = TVImagePipeline.makeSession(), directory: URL = TVImagePipeline.defaultDirectory) {
        self.session = session
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    static var defaultDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("Yorin/images", isDirectory: true)
    }

    private static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: configuration)
    }

    // MARK: Lookup

    /// The memory-cached image for this size, without waiting: what a card shows on its first frame.
    nonisolated static func cached(_ url: String, maxPixel: Int) -> CGImage? {
        memory.object(forKey: key(url, maxPixel) as NSString)?.image
    }

    nonisolated static func key(_ url: String, _ maxPixel: Int) -> String {
        "\(maxPixel)|\(url)"
    }

    /// Loads (or decodes from the disk copy) the image at `maxPixel` on its longest side. Cancelling the calling
    /// task drops the request when no one else waits for it.
    func image(_ url: String, maxPixel: Int, referer: String? = nil) async -> CGImage? {
        let key = Self.key(url, maxPixel)
        if let hit = Self.memory.object(forKey: key as NSString) {
            return hit.image
        }
        let task: Task<Decoded?, Never>
        if var flight = flights[key] {
            flight.waiters += 1
            flights[key] = flight
            task = flight.task
        } else {
            let session = session
            let file = file(for: url)
            task = Task.detached(priority: .utility) {
                await Self.produce(url: url, maxPixel: maxPixel, file: file, session: session, referer: referer)
            }
            flights[key] = Flight(task: task, waiters: 1)
        }
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { await self.release(key) }
        }
        if !Task.isCancelled {
            finish(key)
        }
        return result?.image
    }

    /// Warms the caches for the cards about to scroll in.
    func prefetch(_ urls: [String], maxPixel: Int, referer: String? = nil) {
        for url in urls {
            let key = Self.key(url, maxPixel)
            guard Self.memory.object(forKey: key as NSString) == nil, flights[key] == nil else { continue }
            Task(priority: .utility) { _ = await self.image(url, maxPixel: maxPixel, referer: referer) }
        }
    }

    /// Removes the disk copies (Settings › Storage).
    /// Bytes the picture cache holds on disk.
    func diskSize() -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey]
        )) ?? []
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    func clearDiskCache() {
        Self.memory.removeAllObjects()
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    // MARK: Flights

    private func release(_ key: String) {
        guard var flight = flights[key] else { return }
        flight.waiters -= 1
        if flight.waiters <= 0 {
            flight.task.cancel()
            flights[key] = nil
        } else {
            flights[key] = flight
        }
    }

    private func finish(_ key: String) {
        guard var flight = flights[key] else { return }
        flight.waiters -= 1
        if flight.waiters <= 0 {
            flights[key] = nil
        } else {
            flights[key] = flight
        }
    }

    // MARK: Work (off the actor)

    private static func produce(
        url: String,
        maxPixel: Int,
        file: URL,
        session: URLSession,
        referer: String?
    ) async -> Decoded? {
        if let data = try? Data(contentsOf: file, options: .mappedIfSafe), let decoded = decode(data, maxPixel) {
            store(decoded, url, maxPixel)
            touch(file)
            return decoded
        }
        if let local = URL(string: url), local.isFileURL {
            guard let data = try? Data(contentsOf: local, options: .mappedIfSafe), let decoded = decode(data, maxPixel)
            else { return nil }
            store(decoded, url, maxPixel)
            return decoded
        }
        guard let target = URL(string: url), target.scheme?.hasPrefix("http") == true else { return nil }
        var request = URLRequest(url: target)
        if let referer {
            // Manga sites only serve their covers to their own pages.
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse).map({ (200 ..< 300).contains($0.statusCode) }) ?? true,
              !Task.isCancelled,
              let decoded = decode(data, maxPixel)
        else { return nil }
        try? data.write(to: file, options: .atomic)
        store(decoded, url, maxPixel)
        return decoded
    }

    /// A thumbnail whose longest side is at most `maxPixel`, decoded now (not on first draw).
    static func decode(_ data: Data, _ maxPixel: Int) -> Decoded? {
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary) else { return nil }
        let thumbnail: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnail as CFDictionary).map(Decoded.init)
    }

    private static func store(_ decoded: Decoded, _ url: String, _ maxPixel: Int) {
        let cost = decoded.image.width * decoded.image.height * 4
        memory.setObject(decoded, forKey: key(url, maxPixel) as NSString, cost: cost)
    }

    private static func touch(_ file: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
    }

    private func file(for url: String) -> URL {
        let digest = SHA256.hash(data: Data(url.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(String(digest.prefix(40)))
    }

    /// Drops the oldest disk copies above `limitBytes`; run once at launch, off the main actor.
    func trimDisk(limitBytes: Int = 300 * 1024 * 1024) {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys
        ) else { return }
        var entries = files.compactMap { url -> (URL, Date, Int)? in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            return (url, values.contentModificationDate ?? .distantPast, values.fileSize ?? 0)
        }
        var total = entries.reduce(0) { $0 + $1.2 }
        entries.sort { $0.1 < $1.1 }
        for entry in entries where total > limitBytes {
            try? FileManager.default.removeItem(at: entry.0)
            total -= entry.2
        }
    }
}
