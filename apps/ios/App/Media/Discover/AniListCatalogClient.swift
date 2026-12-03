import CryptoKit
import Foundation

/// AniList asked us to slow down and nothing cached could stand in. `retryAt` is when it accepts requests again.
struct AniListRateLimited: LocalizedError, Equatable {
    let retryAt: Date

    var errorDescription: String? {
        "AniList is busy. Try again in a minute."
    }
}

struct AniListHTTPError: LocalizedError, Equatable {
    let status: Int

    var errorDescription: String? {
        "AniList answered with HTTP \(status)."
    }
}

/// What the client needs from an HTTP answer.
struct AniListResponse: Sendable {
    var status: Int
    var retryAfter: String?
    var body: Data
}

/// Stored AniList answers: the body and when it was fetched.
protocol CatalogCache: Sendable {
    func get(_ key: String) -> (fetchedAt: Date, body: Data)?
    func put(_ key: String, fetchedAt: Date, body: Data)
}

final class MemoryCatalogCache: CatalogCache, @unchecked Sendable {
    private var entries: [String: (Date, Data)] = [:]
    private let lock = NSLock()

    func get(_ key: String) -> (fetchedAt: Date, body: Data)? {
        lock.withLock { entries[key].map { (fetchedAt: $0.0, body: $0.1) } }
    }

    func put(_ key: String, fetchedAt: Date, body: Data) {
        lock.withLock { entries[key] = (fetchedAt, body) }
    }
}

/// One file per request under `directory`, with a memory layer in front; survives restarts.
final class FileCatalogCache: CatalogCache, @unchecked Sendable {
    private let directory: URL
    private let memory = MemoryCatalogCache()

    init(directory: URL) {
        self.directory = directory
    }

    static var defaultDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("anilist-catalog", isDirectory: true)
    }

    func get(_ key: String) -> (fetchedAt: Date, body: Data)? {
        if let cached = memory.get(key) {
            return cached
        }
        guard let data = try? Data(contentsOf: file(key)), let newline = data.firstIndex(of: 0x0A),
              let stamp = String(data: data[..<newline], encoding: .utf8).flatMap(TimeInterval.init)
        else { return nil }
        let entry = (fetchedAt: Date(timeIntervalSince1970: stamp), body: Data(data[(newline + 1)...]))
        memory.put(key, fetchedAt: entry.fetchedAt, body: entry.body)
        return entry
    }

    func put(_ key: String, fetchedAt: Date, body: Data) {
        memory.put(key, fetchedAt: fetchedAt, body: body)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var data = Data("\(fetchedAt.timeIntervalSince1970)\n".utf8)
        data.append(body)
        try? data.write(to: file(key), options: .atomic)
    }

    private func file(_ key: String) -> URL {
        directory.appendingPathComponent("\(key).json")
    }
}

/// AniList's public GraphQL API for Discover and Schedule, without an account. Answers are cached for `ttl` (6 h; the
/// schedule for `scheduleTTL`). Requests go one at a time, `gap` apart. A 429 is honoured: its `Retry-After` blocks
/// further requests until then, and meanwhile a stale cached answer is served when there is one.
actor AniListCatalogClient {
    typealias Transport = @Sendable (Data) async throws -> AniListResponse

    static let shared = AniListCatalogClient(cache: FileCatalogCache(directory: FileCatalogCache.defaultDirectory))
    static let maxSchedulePages = 4
    private static let defaultRetryAfter: TimeInterval = 60
    private static let maxInlineWait: TimeInterval = 3

    private let transport: Transport
    private let cache: CatalogCache
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (TimeInterval) async -> Void
    private let ttl: TimeInterval
    private let scheduleTTL: TimeInterval
    private let gap: TimeInterval
    private var nextAt = Date.distantPast
    private(set) var blockedUntil = Date.distantPast
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(
        transport: @escaping Transport = AniListCatalogClient.urlSession,
        cache: CatalogCache,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) },
        ttl: TimeInterval = 6 * 3600,
        scheduleTTL: TimeInterval = 30 * 60,
        gap: TimeInterval = 0.35
    ) {
        self.transport = transport
        self.cache = cache
        self.now = now
        self.sleep = sleep
        self.ttl = ttl
        self.scheduleTTL = scheduleTTL
        self.gap = gap
    }

    func browse(_ query: CatalogQuery, page: Int = 1, perPage: Int = 20) async throws -> CatalogPage {
        try await AniListParser.page(post(AniListQueries.browse(query, page: page, perPage: perPage), ttl: ttl))
    }

    func recommendations(id: Int) async throws -> [CatalogMedia] {
        try await AniListParser.recommendations(post(AniListQueries.recommendations(id: id), ttl: ttl))
    }

    func media(id: Int) async throws -> CatalogMedia? {
        try await AniListParser.single(post(AniListQueries.media(id: id), ttl: ttl))
    }

    func search(_ text: String, adult: Bool) async throws -> [CatalogMedia] {
        try await browse(CatalogQuery(sort: .searchMatch, search: text, adult: adult), perPage: 10).items
    }

    /// Every episode airing between `from` and `to`, in time order (at most `maxSchedulePages` pages).
    func schedule(from: Date, to: Date) async throws -> [AiringEntry] {
        var all: [AiringEntry] = []
        for page in 1 ... Self.maxSchedulePages {
            let body = try await post(
                AniListQueries.schedule(
                    from: Int(from.timeIntervalSince1970) - 1,
                    to: Int(to.timeIntervalSince1970),
                    page: page
                ),
                ttl: scheduleTTL
            )
            let (entries, more) = AniListParser.schedule(body)
            all += entries
            if !more {
                break
            }
        }
        var seen: Set<Int> = []
        return all.filter { seen.insert($0.id).inserted }
    }

    static func cacheKey(_ body: Data) -> String {
        SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined().prefix(32).description
    }

    private func post(_ body: Data, ttl: TimeInterval) async throws -> Data {
        let key = Self.cacheKey(body)
        let cached = cache.get(key)
        if let cached, now().timeIntervalSince(cached.fetchedAt) < ttl {
            return cached.body
        }
        if now() < blockedUntil {
            if let cached {
                return cached.body
            }
            throw AniListRateLimited(retryAt: blockedUntil)
        }
        do {
            let fresh = try await fetch(body)
            cache.put(key, fetchedAt: now(), body: fresh)
            return fresh
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if let cached {
                return cached.body
            }
            throw error
        }
    }

    /// One request at a time: the actor alone would interleave them at each `await`.
    private func fetch(_ body: Data) async throws -> Data {
        await acquire()
        defer { release() }
        for attempt in 0 ..< 2 {
            let wait = max(nextAt, blockedUntil).timeIntervalSince(now())
            if wait > 0 {
                await sleep(wait)
            }
            try Task.checkCancellation()
            nextAt = now().addingTimeInterval(gap)
            let response = try await transport(body)
            switch response.status {
            case 200:
                return response.body
            case 429:
                let seconds = response.retryAfter.flatMap { TimeInterval($0.trimmingCharacters(in: .whitespaces)) }
                    ?? Self.defaultRetryAfter
                blockedUntil = now().addingTimeInterval(seconds)
                // A short wait is worth sitting out once; a long one fails the row so it can show Retry.
                if attempt > 0 || seconds > Self.maxInlineWait {
                    throw AniListRateLimited(retryAt: blockedUntil)
                }
            case 404:
                // AniList answers a search or recommendation lookup without a match with 404.
                return Data(#"{"data":{}}"#.utf8)
            default:
                throw AniListHTTPError(status: response.status)
            }
        }
        throw AniListRateLimited(retryAt: blockedUntil)
    }

    private func acquire() async {
        guard busy else {
            busy = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty {
            busy = false
        } else {
            waiters.removeFirst().resume()
        }
    }

    static let urlSession: Transport = { body in
        var request = URLRequest(url: AniListQueries.endpoint, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        return AniListResponse(
            status: http?.statusCode ?? 0,
            retryAfter: http?.value(forHTTPHeaderField: "Retry-After"),
            body: data
        )
    }
}
