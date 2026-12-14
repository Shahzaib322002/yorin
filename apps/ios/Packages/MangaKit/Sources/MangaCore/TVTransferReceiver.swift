import CryptoKit
import Foundation

/// The TV's side of "Send to TV": one transfer offer, the one-endpoint HTTP parsing and the local-network check. A
/// port of the Android receiver (`mihon.feature.transfer`: `TransferSession`, `TransferServer`, `LanAddress`), so the
/// unchanged iPhone sender (`TVTransferSender`) works with Apple TV. The socket itself lives in the app (`App/TV`).
///
/// One session accepts exactly one sealed body, for 5 minutes, and gives up after 5 bad attempts.
public final class TVTransferSession: @unchecked Sendable {
    public enum Outcome: Equatable, Sendable {
        case accepted(Data)
        case rejected(status: Int, reason: String)
    }

    public static let ttl: TimeInterval = 5 * 60
    public static let maxFailures = 5

    public let token: String
    public let key: Data
    public let expiresAt: Date
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var used = false
    private var failures = 0

    public init(
        token: String = TVTransferSession.newToken(),
        key: Data = TVTransferSession.newKey(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.token = token
        self.key = key
        self.now = now
        expiresAt = now().addingTimeInterval(Self.ttl)
    }

    public static func newKey() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    /// 16 random bytes, base64url without padding (as Android's `TransferCrypto.newToken`).
    public static func newToken() -> String {
        SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }.base64URLString
    }

    public var isOpen: Bool {
        lock.withLock { !used && failures < Self.maxFailures && now() <= expiresAt }
    }

    public func invite(host: String, port: Int) -> TVTransferInvite {
        TVTransferInvite(host: host, port: port, token: token, key: key)
    }

    /// Checks the token header, opens the body and marks the session used.
    public func receive(tokenHeader: String?, body: Data) -> Outcome {
        lock.withLock {
            if used {
                return .rejected(status: 410, reason: "Already used")
            }
            if now() > expiresAt {
                return .rejected(status: 410, reason: "Expired")
            }
            if failures >= Self.maxFailures {
                return .rejected(status: 429, reason: "Too many attempts")
            }
            guard let tokenHeader, Self.constantTimeEqual(Data(tokenHeader.utf8), Data(token.utf8)) else {
                failures += 1
                return .rejected(status: 403, reason: "Bad token")
            }
            guard body.count > 12 + 16, let plain = try? TVTransferCrypto.open(body, key: key, token: token) else {
                failures += 1
                return .rejected(status: 400, reason: "Bad payload")
            }
            used = true
            return .accepted(plain)
        }
    }

    private static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        return zip(lhs, rhs).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

/// The request line and headers of the sender's `POST /transfer`, and the replies, as the Android server writes them.
public enum TVTransferHTTP {
    public static let path = "/transfer"
    public static let maxHead = 16 * 1024
    public static let maxBody = 128 * 1024 * 1024

    public struct Head: Equatable, Sendable {
        public var method: String
        public var path: String
        /// Header names lowercased.
        public var headers: [String: String]
    }

    public enum Verdict: Equatable, Sendable {
        /// Read `length` body bytes (after sending `100 Continue` when `expectContinue`).
        case proceed(length: Int, expectContinue: Bool)
        case reply(status: Int, reason: String)
    }

    /// The offset just past the blank line ending the head, or nil while the head is incomplete.
    public static func headEnd(in data: Data) -> Int? {
        let marker = Data("\r\n\r\n".utf8)
        return data.range(of: marker)?.upperBound.advanced(by: -data.startIndex)
    }

    public static func parseHead(_ data: Data) -> Head? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: "\r\n")
        let request = (lines.first ?? "").split(separator: " ")
        guard request.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":"), colon != line.startIndex else { continue }
            headers[line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()] =
                line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return Head(method: String(request[0]), path: String(request[1]), headers: headers)
    }

    /// What to do with a request before its body is read (the Android server's order of checks).
    public static func verdict(for head: Head, sessionIsOpen: Bool) -> Verdict {
        guard head.method == "POST", head.path == path else { return .reply(status: 404, reason: "Not found") }
        guard sessionIsOpen else { return .reply(status: 410, reason: "Closed") }
        guard let length = head.headers["content-length"].flatMap({ Int($0) }) else {
            return .reply(status: 411, reason: "Length required")
        }
        guard length > 0, length <= maxBody else { return .reply(status: 413, reason: "Too large") }
        return .proceed(length: length, expectContinue: head.headers["expect"]?.lowercased() == "100-continue")
    }

    public static let continueResponse = Data("HTTP/1.1 100 Continue\r\n\r\n".utf8)

    public static func response(status: Int, error: String?) -> Data {
        let body = error.map { "{\"ok\":false,\"error\":\"\($0)\"}" } ?? "{\"ok\":true}"
        let text = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Error")\r\nContent-Type: application/json\r\n"
            + "Content-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        return Data(text.utf8)
    }
}

/// Only peers on the local network may post: private IPv4, link-local, unique-local IPv6 or loopback.
public enum TVTransferLAN {
    /// `bytes` is an IPv4 (4) or IPv6 (16) address.
    public static func isLocalPeer(_ bytes: [UInt8]) -> Bool {
        switch bytes.count {
        case 4:
            let (first, second) = (bytes[0], bytes[1])
            return first == 127 || first == 10 || (first == 172 && (16 ... 31).contains(second))
                || (first == 192 && second == 168) || (first == 169 && second == 254)
                || (first == 100 && second & 0xC0 == 64)
        case 16:
            if bytes.dropLast().allSatisfy({ $0 == 0 }), bytes[15] == 1 {
                return true
            }
            if bytes[0] == 0xFE, bytes[1] & 0xC0 == 0x80 {
                return true
            }
            if bytes[0] & 0xFE == 0xFC {
                return true
            }
            if bytes[..<10].allSatisfy({ $0 == 0 }), bytes[10] == 0xFF, bytes[11] == 0xFF {
                return isLocalPeer(Array(bytes[12...]))
            }
            return false
        default:
            return false
        }
    }

    /// The TV's private IPv4 address on Wi-Fi or Ethernet (`en*`), if it has one.
    public static func currentIPv4() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var found: [(name: String, address: String)] = []
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard let address = entry.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET),
                  Int32(entry.ifa_flags) & IFF_UP != 0, Int32(entry.ifa_flags) & IFF_LOOPBACK == 0
            else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(
                address,
                socklen_t(address.pointee.sa_len),
                &host,
                socklen_t(host.count),
                nil,
                0,
                NI_NUMERICHOST
            ) == 0
            else { continue }
            let text = String(cString: host)
            let octets = text.split(separator: ".").compactMap { UInt8($0) }
            // Site-local only (10/8, 172.16/12, 192.168/16), as Android's `isSiteLocalAddress`.
            guard octets.count == 4, isLocalPeer(octets), octets[0] != 127, octets[0] != 169, octets[0] != 100
            else { continue }
            found.append((String(cString: entry.ifa_name), text))
        }
        return found.sorted { ($0.name.hasPrefix("en") ? 0 : 1) < ($1.name.hasPrefix("en") ? 0 : 1) }.first?.address
    }
}

extension Data {
    var base64URLString: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

public extension TVTransferInvite {
    /// What the TV's QR code carries: `yorin-transfer://<ip>:<port>?t=<token>&k=<base64url key>&v=1`.
    var uri: String {
        "\(Self.scheme)://\(host):\(port)?t=\(token)&k=\(key.base64URLString)&v=\(Self.version)"
    }
}
