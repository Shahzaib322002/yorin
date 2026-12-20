import Foundation

/// Novel Updates (tracker 7710) and NovelList (tracker 7711): reading lists without a public api, logged in through
/// the site's own page in a web view, ports of Android's `NovelUpdatesApi`, `NovelListApi` and `NovelTrackers`. The
/// list statuses are the shared ones (1 reading, 2 completed, 3 on hold, 4 dropped, 5 plan to read, 6 rereading).
public enum NovelSites {
    public static let novelUpdatesID = 7710
    public static let novelListID = 7711

    public static func name(_ trackerID: Int) -> String {
        switch trackerID {
        case novelUpdatesID: "Novel Updates"
        case novelListID: "NovelList"
        default: "Tracker \(trackerID)"
        }
    }

    /// The lettered badge: initials and brand colour (0xRRGGBB).
    public static func initials(_ trackerID: Int) -> String {
        trackerID == novelUpdatesID ? "NU" : "NL"
    }

    public static func brandColor(_ trackerID: Int) -> UInt32 {
        trackerID == novelUpdatesID ? 0x1B6EA8 : 0x6D4AFF
    }

    /// The status a missing or unknown stored value stands for.
    static func status(_ stored: Int) -> Int {
        (1 ... 6).contains(stored) ? stored : 1
    }
}

public struct NovelSiteHit: Equatable, Sendable {
    public var remoteID: Int64
    public var title: String
    public var altTitles: [String]
    public var cover: String?
    public var url: String
}

/// The user's entry as the site holds it: progress is chapters read.
public struct NovelSiteEntry: Equatable, Sendable {
    public var remoteID: Int64
    public var status: Int
    public var progress: Int
    public var score: Double
    public var remoteURL: String
}

/// The part of a novel track the sites need.
public struct NovelSiteTrack: Equatable, Sendable {
    public var remoteID: Int64
    public var status: Int
    public var lastChapterRead: Double
    public var score: Double
    public var remoteURL: String

    public init(remoteID: Int64, status: Int, lastChapterRead: Double, score: Double, remoteURL: String) {
        self.remoteID = remoteID
        self.status = status
        self.lastChapterRead = lastChapterRead
        self.score = score
        self.remoteURL = remoteURL
    }
}

public enum NovelSiteError: Error, Equatable, LocalizedError {
    /// The session is missing, refused or a challenge page came back: log in again.
    case needsLogin(String)
    case http(Int)
    case message(String)

    public var errorDescription: String? {
        switch self {
        case let .needsLogin(site): "Not authenticated: Log in to \(site) again"
        case let .http(code): "The site answered HTTP \(code)."
        case let .message(text): text
        }
    }
}

/// What a tracker needs of its login.
public protocol NovelWebSession: Sendable {
    var isLoggedIn: Bool { get }
    func secret() -> String?
    func save(_ secret: String)
}

public struct NovelWebReply: Sendable {
    public var code: Int
    public var body: String

    public init(code: Int, body: String) {
        self.code = code
        self.body = body
    }
}

/// Sends one request; tests answer from a script instead of the network.
public typealias NovelWebTransport = @Sendable (URLRequest) async throws -> NovelWebReply

/// One request at a time, a short pause between two: how these sites without an api are asked.
public actor NovelRequestGate {
    private let pause: Double
    private var last: Date = .distantPast
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init(pauseSeconds: Double = 0.6) {
        pause = pauseSeconds
    }

    private func acquire() async {
        if busy {
            await withCheckedContinuation { waiters.append($0) }
        } else {
            busy = true
        }
    }

    private func release() {
        last = Date()
        if waiters.isEmpty {
            busy = false
        } else {
            waiters.removeFirst().resume()
        }
    }

    public func run<T: Sendable>(_ block: @Sendable () async throws -> T) async throws -> T {
        await acquire()
        do {
            let wait = last.addingTimeInterval(pause).timeIntervalSinceNow
            if wait > 0 {
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
            let result = try await block()
            release()
            return result
        } catch {
            release()
            throw error
        }
    }
}

enum SiteText {
    static func formEncode(_ pairs: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let text = pairs.map { key, value in
            let name = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let text = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(name)=\(text)"
        }.joined(separator: "&")
        return Data(text.utf8)
    }

    /// Capture groups of the first match (index 0 is the whole match).
    static func first(_ pattern: String, in text: String, options: NSRegularExpression.Options = []) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range) else { return nil }
        return (0 ..< match.numberOfRanges).map { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
        }
    }

    static func all(_ pattern: String, in text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).map { match in
            (0 ..< match.numberOfRanges).map { index in
                Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
            }
        }
    }
}
