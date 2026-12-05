import Foundation

/// P2P from one episode to the next, and what happens when a torrent gets no peers (docs/MEDIA_PLAN.md, "P2P: next
/// episode, start deadline, retries"; the desktop's `p2p-continuity.ts` and Android follow the same rules).
public enum StreamProvider {
    /// The P2P offer label's suffix ("Seeder · P2P").
    public static let p2pSuffix = " · P2P"

    /// The add-on or source a stream label belongs to: "Seeder · P2P" and a started torrent's "Seeder" are both
    /// "Seeder". nil for an empty label.
    public static func name(_ label: String?) -> String? {
        guard var label = label?.trimmingCharacters(in: .whitespaces), !label.isEmpty else { return nil }
        if label.hasSuffix(p2pSuffix) {
            label.removeLast(p2pSuffix.count)
        }
        return label.isEmpty ? nil : label
    }

    /// Whether `label` is one of `provider`'s streams (P2P or not).
    public static func matches(_ label: String?, provider: String?) -> Bool {
        guard let provider = name(provider) else { return false }
        return name(label) == provider
    }

    /// The release group of a release or file name: "Show.S01E02.1080p.WEB-DL.x264-NTb.mkv" → "NTb",
    /// "[SubsPlease] Show - 02 (1080p).mkv" → "SubsPlease". Lower-cased; nil when there is none.
    public static func releaseGroup(_ name: String?) -> String? {
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        if name.hasPrefix("["), let close = name.firstIndex(of: "]") {
            let group = name[name.index(after: name.startIndex) ..< close].trimmingCharacters(in: .whitespaces)
            return group.isEmpty ? nil : group.lowercased()
        }
        var base = name
        if let dot = base.lastIndex(of: "."), base.distance(from: dot, to: base.endIndex) <= 5 {
            base = String(base[..<dot])
        }
        guard let dash = base.lastIndex(of: "-") else { return nil }
        let group = base[base.index(after: dash)...]
        guard (2 ... 20).contains(group.count), group.allSatisfy({ $0.isLetter || $0.isNumber }),
              !group.allSatisfy(\.isNumber) else { return nil }
        return group.lowercased()
    }
}

/// What a stream that played was: the next episode looks for the same.
public struct StreamTrait: Sendable, Hashable, Codable {
    /// `StreamProvider.name` of its label.
    public var provider: String
    public var isP2P: Bool
    /// Height ("1080p" → 1080), when known.
    public var resolution: Int?
    public var sizeBytes: Int64?
    /// Lower-cased (`StreamProvider.releaseGroup`).
    public var releaseGroup: String?

    public init(
        provider: String,
        isP2P: Bool,
        resolution: Int? = nil,
        sizeBytes: Int64? = nil,
        releaseGroup: String? = nil
    ) {
        self.provider = provider
        self.isP2P = isP2P
        self.resolution = resolution
        self.sizeBytes = sizeBytes
        self.releaseGroup = releaseGroup
    }
}

/// One stream the next episode could start with, as `SameSourceRule` sees it.
public struct SourceCandidate: Sendable, Hashable {
    public var label: String?
    public var isP2P: Bool
    public var resolution: Int?
    public var sizeBytes: Int64?
    public var releaseGroup: String?
    /// A P2P torrent fits in free space (`TorrentSpace.fits`); always true for web streams and unknown sizes.
    public var fits: Bool

    public init(
        label: String?,
        isP2P: Bool,
        resolution: Int? = nil,
        sizeBytes: Int64? = nil,
        releaseGroup: String? = nil,
        fits: Bool = true
    ) {
        self.label = label
        self.isP2P = isP2P
        self.resolution = resolution
        self.sizeBytes = sizeBytes
        self.releaseGroup = releaseGroup
        self.fits = fits
    }
}

/// Rule 1: the next episode keeps the source and kind.
public enum SameSourceRule {
    /// `items` with the previous provider's streams of the same kind first (same resolution, then the same release
    /// group, then the nearest size), then that provider's other kind, then everything else in the order given. A P2P
    /// torrent that can't fit is never moved forward.
    public static func order<Item>(
        _ items: [Item],
        previous: StreamTrait,
        describe: (Item) -> SourceCandidate
    ) -> [Item] {
        var sameKind: [SameSourceRanked<Item>] = []
        var otherKind: [Item] = []
        var rest: [Item] = []
        for (index, item) in items.enumerated() {
            let candidate = describe(item)
            guard candidate.fits || !candidate.isP2P,
                  StreamProvider.matches(candidate.label, provider: previous.provider) else {
                rest.append(item)
                continue
            }
            if candidate.isP2P == previous.isP2P {
                sameKind.append(SameSourceRanked(index: index, key: closeness(candidate, to: previous), item: item))
            } else {
                otherKind.append(item)
            }
        }
        let sorted = sameKind.sorted { lhs, rhs in
            lhs.key == rhs.key ? lhs.index < rhs.index : lhs.key.lexicographicallyPrecedes(rhs.key)
        }
        return sorted.map(\.item) + otherKind + rest
    }

    /// Lower is closer: resolution steps away, a different release group, size difference in tenths.
    static func closeness(_ candidate: SourceCandidate, to previous: StreamTrait) -> [Int] {
        let steps: Int = if let had = previous.resolution, let has = candidate.resolution {
            abs(step(had) - step(has))
        } else {
            previous.resolution == nil && candidate.resolution == nil ? 0 : 1
        }
        let group: Int = if let had = previous.releaseGroup {
            candidate.releaseGroup == had ? 0 : 1
        } else {
            0
        }
        let size: Int = if let had = previous.sizeBytes, had > 0, let has = candidate.sizeBytes, has > 0 {
            min(100, Int((abs(Double(has - had)) / Double(had) * 10).rounded()))
        } else {
            previous.sizeBytes == nil ? 0 : 100
        }
        return [steps, group, size]
    }

    /// 2160 → 0, 1440 → 1, 1080 → 2, 720 → 3, 576/480 → 4, lower → 5.
    static func step(_ height: Int) -> Int {
        switch height {
        case 2000...: 0
        case 1300 ..< 2000: 1
        case 1000 ..< 1300: 2
        case 700 ..< 1000: 3
        case 470 ..< 700: 4
        default: 5
        }
    }
}

/// One stream of the previous provider and kind, with how close it is.
struct SameSourceRanked<Item> {
    let index: Int
    let key: [Int]
    let item: Item
}

/// Rule 2: how long a stream may take to start.
public enum P2PStartRule {
    /// Torrent info and peers (the engine gives up resolving after 60 s).
    public static let torrentStartSeconds: Double = 100

    /// A P2P start always gets the torrent deadline, whatever started it; a web stream its own.
    public static func deadline(isP2P: Bool, webSeconds: Double) -> Double {
        isP2P ? max(webSeconds, torrentStartSeconds) : webSeconds
    }
}

/// Why a P2P torrent failed, for `P2PRetryRule`.
public enum P2PFailure: Sendable, Hashable {
    /// No torrent info or no peers by the deadline ("No peers found for this torrent", the player's timeout).
    case noPeers
    /// The video doesn't fit in free space.
    case noSpace
    /// Torrents can't start at all here: streaming off, needs a VPN, the explanation not accepted.
    case blocked
    /// Anything else (no video file, stalled, ended early).
    case other

    /// From the engine's or the player's message.
    public static func classify(_ message: String) -> P2PFailure {
        let lower = message.lowercased()
        if lower.contains("no peers") || lower.contains("took too long") || lower.contains("timed out") {
            return .noPeers
        }
        if lower.contains("free space") {
            return .noSpace
        }
        if lower.contains("vpn") || lower.contains("streaming is off") || lower.contains("needs your ok")
            || lower.contains("accept how torrent") {
            return .blocked
        }
        return .other
    }
}

/// A P2P torrent the failed one could be replaced with (the same episode's list, in its order).
public struct P2PCandidate: Sendable, Hashable {
    /// The listed offer's URL (`yorin-torrent://…`).
    public var key: String
    public var label: String?
    public var fits: Bool
    public var tried: Bool

    public init(key: String, label: String?, fits: Bool = true, tried: Bool = false) {
        self.key = key
        self.label = label
        self.fits = fits
        self.tried = tried
    }
}

/// What one episode's P2P attempts were.
public struct P2PAttempts: Sendable, Hashable {
    /// Torrents started (offer keys), first start only, per provider.
    public var started: [String: [String]] = [:]
    /// Torrents already started again (one per episode).
    public var retried: Set<String> = []

    public init() {}

    public mutating func didStart(_ key: String, provider: String) {
        if started[provider]?.contains(key) != true {
            started[provider, default: []].append(key)
        }
    }
}

public enum P2PRetryStep: Sendable, Hashable {
    /// Start the same torrent again from scratch.
    case retry(key: String)
    /// Start this torrent of the same add-on.
    case next(key: String)
    /// The add-on is done: failover goes on to other sources (no other P2P on its own).
    case fallBack
}

/// Rule 3: retry, then the next torrent of the same add-on, then other sources.
public enum P2PRetryRule {
    /// Torrents from one add-on per episode (retries don't count).
    public static let torrentsPerAddon = 3

    public static func step(
        failedKey: String,
        provider: String,
        failure: P2PFailure,
        attempts: P2PAttempts,
        candidates: [P2PCandidate]
    ) -> P2PRetryStep {
        if failure == .blocked {
            return .fallBack
        }
        // One retry per episode: the torrent it started with (later ones go straight to the next).
        if failure == .noPeers, attempts.retried.isEmpty {
            return .retry(key: failedKey)
        }
        let started = attempts.started[provider] ?? []
        guard Set(started + [failedKey]).count < torrentsPerAddon else { return .fallBack }
        let next = candidates.first { candidate in
            candidate.key != failedKey && !candidate.tried && candidate.fits && !started.contains(candidate.key)
                && StreamProvider.matches(candidate.label, provider: provider)
        }
        return next.map { .next(key: $0.key) } ?? .fallBack
    }

    /// The notice while it happens: "No peers yet · retrying…", "Trying the next Seeder stream…".
    public static func notice(_ step: P2PRetryStep, provider: String) -> String? {
        switch step {
        case .retry: "No peers yet · retrying…"
        case .next: "Trying the next \(provider) stream…"
        case .fallBack: nil
        }
    }
}
