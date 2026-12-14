import Darwin
import Foundation

/// Keeps sources off the local network: no loopback, private, link-local, CGNAT or multicast
/// addresses and no `localhost` / `.local` names, checked on the URL and again after DNS resolution
/// (a public name can resolve to a private address). Used for media sources (the host's half of the rule in
/// docs/MEDIA-HOST.md; `MediaNetworkGuard` there), novel plugins and plugin-supplied images and files. Not for
/// servers the user added themselves (OPDS book servers, Suwayomi, Stremio add-ons).
public struct NetworkGuard: Sendable {
    /// Resolves a host name to its addresses (IPv4 and IPv6 text). Injectable for tests.
    public typealias Resolver = @Sendable (String) async throws -> [String]

    private let resolver: Resolver

    public init(resolver: @escaping Resolver = NetworkGuard.systemResolver) {
        self.resolver = resolver
    }

    public struct Refused: Error, Sendable, Hashable, LocalizedError {
        public let reason: String
        public var errorDescription: String? {
            reason
        }
    }

    /// Throws `Refused` when `url` may not be fetched.
    public func check(_ url: URL) async throws {
        if let reason = Self.literalReason(url) {
            throw Refused(reason: reason)
        }
        let host = Self.host(of: url)
        if Self.isIPLiteral(host) {
            return
        }
        let addresses: [String]
        do {
            addresses = try await resolver(host)
        } catch {
            throw Refused(reason: "could not resolve \(host)")
        }
        if let blocked = addresses.first(where: Self.isBlockedAddress) {
            throw Refused(reason: "\(host) resolves to a private or loopback address (\(blocked))")
        }
    }

    /// Why `url` is refused before any DNS lookup, or nil.
    public static func literalReason(_ url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return "only http and https URLs can be fetched"
        }
        let host = host(of: url)
        guard !host.isEmpty else { return "the URL has no host" }
        let localSuffixes = [".localhost", ".local", ".internal", ".lan", ".home.arpa"]
        if host == "localhost" || localSuffixes.contains(where: host.hasSuffix) {
            return "local hosts cannot be fetched"
        }
        if isIPLiteral(host), isBlockedAddress(host) {
            return "private and loopback addresses cannot be fetched"
        }
        return nil
    }

    /// Lower-case host without brackets or a trailing dot.
    static func host(of url: URL) -> String {
        var host = (url.host(percentEncoded: false) ?? "").lowercased()
        if host.hasPrefix("["), host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        if host.hasSuffix(".") {
            host.removeLast()
        }
        return host
    }

    static func isIPLiteral(_ host: String) -> Bool {
        ipv4Bytes(host) != nil || ipv6Bytes(host) != nil
    }

    /// Whether an address (IPv4 or IPv6 text) is loopback, private, link-local, CGNAT, unspecified
    /// or multicast.
    public static func isBlockedAddress(_ address: String) -> Bool {
        if let bytes = ipv4Bytes(address) {
            return isBlockedIPv4(bytes)
        }
        guard let bytes = ipv6Bytes(address) else { return false }
        // IPv4-mapped (::ffff:a.b.c.d) and IPv4-compatible forms: judge the embedded address.
        if bytes[0 ..< 10].allSatisfy({ $0 == 0 }), bytes[10] == 0xFF, bytes[11] == 0xFF {
            return isBlockedIPv4(Array(bytes[12 ..< 16]))
        }
        if bytes.allSatisfy({ $0 == 0 }) {
            return true
        } // ::
        if bytes[0 ..< 15].allSatisfy({ $0 == 0 }), bytes[15] == 1 {
            return true
        } // ::1
        if bytes[0] & 0xFE == 0xFC {
            return true
        } // fc00::/7 unique local
        if bytes[0] == 0xFE, bytes[1] & 0xC0 == 0x80 {
            return true
        } // fe80::/10 link-local
        if bytes[0] == 0xFF {
            return true
        } // multicast
        return false
    }

    private static func isBlockedIPv4(_ bytes: [UInt8]) -> Bool {
        let first = bytes[0]
        let second = bytes[1]
        return first == 0 || first == 10 || first == 127 || (first == 169 && second == 254)
            || (first == 172 && (16 ... 31).contains(second)) || (first == 192 && second == 168)
            || (first == 100 && (64 ... 127).contains(second)) || first >= 224
    }

    private static func ipv4Bytes(_ text: String) -> [UInt8]? {
        var address = in_addr()
        guard inet_pton(AF_INET, text, &address) == 1 else { return nil }
        return withUnsafeBytes(of: &address) { Array($0) }
    }

    private static func ipv6Bytes(_ text: String) -> [UInt8]? {
        var address = in6_addr()
        // Drop a zone index (fe80::1%en0).
        let plain = text.split(separator: "%", maxSplits: 1).first.map(String.init) ?? text
        guard inet_pton(AF_INET6, plain, &address) == 1 else { return nil }
        return withUnsafeBytes(of: &address) { Array($0) }
    }

    /// `getaddrinfo` on a background thread.
    public static let systemResolver: Resolver = { host in
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try resolve(host) })
            }
        }
    }

    private static func resolve(_ host: String) throws -> [String] {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(host, nil, &hints, &list)
        guard status == 0, let first = list else { throw URLError(.cannotFindHost) }
        defer { freeaddrinfo(first) }
        var addresses: [String] = []
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let entry = cursor {
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let status = getnameinfo(
                entry.pointee.ai_addr, entry.pointee.ai_addrlen, &buffer, socklen_t(buffer.count),
                nil, 0, NI_NUMERICHOST
            )
            let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            if status == 0, let text = String(bytes: bytes, encoding: .utf8) {
                addresses.append(text)
            }
            cursor = entry.pointee.ai_next
        }
        return addresses
    }
}

/// A redirect delegate that checks every hop with a `NetworkGuard` (scheme, name, address) and caps the count. A
/// refused hop ends the redirect chain; the caller reads `refusal` afterwards and throws it.
public final class GuardedRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let networkGuard: NetworkGuard
    private let maxRedirects: Int
    private let lock = NSLock()
    private var count = 0
    private var refused: Error?
    private let rewrite: (@Sendable (HTTPURLResponse, URLRequest) -> URLRequest)?

    /// - Parameter rewrite: adjusts the request of an allowed hop (drop `Authorization` across origins, set cookies).
    public init(
        networkGuard: NetworkGuard,
        maxRedirects: Int = 5,
        rewrite: (@Sendable (HTTPURLResponse, URLRequest) -> URLRequest)? = nil
    ) {
        self.networkGuard = networkGuard
        self.maxRedirects = maxRedirects
        self.rewrite = rewrite
    }

    /// Why a hop was refused, or nil.
    public var refusal: Error? {
        lock.withLock { refused }
    }

    public func urlSession(
        _: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        let hop = lock.withLock { () -> Int in
            count += 1
            return count
        }
        guard hop <= maxRedirects else {
            lock.withLock { refused = NetworkGuard.Refused(reason: "too many redirects") }
            task.cancel()
            return nil
        }
        guard let url = request.url else { return nil }
        do {
            try await networkGuard.check(url)
        } catch {
            lock.withLock { refused = error }
            task.cancel()
            return nil
        }
        return rewrite?(response, request) ?? request
    }
}
