import Foundation

/// The "new on my reads" cursor (README v6, "No repeats"): the server's own `created_at` text in
/// UTC with all six fractional digits and a `Z`, e.g. `2026-11-11T10:00:00.123456Z`. A `Date`
/// would lose the microseconds (so `created_at > cursor` kept matching the newest row) and an
/// `+00:00` offset turns into a space in a query string.
enum AlertStamp {
    private static let pattern = try? NSRegularExpression(
        pattern: #"^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2}):(\d{2})(?:\.(\d+))?\s*(Z|z|[+\- ]\d{2}(?::?\d{2})?)?$"#
    )

    private static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }

    /// The normalised stamp for a Postgres/ISO timestamp, nil when it isn't one. No zone reads as UTC.
    static func normalize(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespaces)
        let range = NSRange(text.startIndex..., in: text)
        guard let match = pattern?.firstMatch(in: text, range: range) else { return nil }
        func group(_ index: Int) -> String? {
            Range(match.range(at: index), in: text).map { String(text[$0]) }
        }
        let numbers = (1 ... 6).compactMap { group($0).flatMap(Int.init) }
        guard numbers.count == 6 else { return nil }
        let parts = DateComponents(
            year: numbers[0], month: numbers[1], day: numbers[2],
            hour: numbers[3], minute: numbers[4], second: numbers[5]
        )
        guard let wall = utc.date(from: parts) else { return nil }
        let seconds = wall.addingTimeInterval(-TimeInterval(offsetSeconds(group(8))))
        let fraction = String(((group(7) ?? "") + "000000").prefix(6))
        return wholeSeconds(seconds) + "." + fraction + "Z"
    }

    /// A stamp for a local clock time (the first check's "now").
    static func make(_ date: Date) -> String {
        let interval = date.timeIntervalSince1970
        let whole = interval.rounded(.down)
        let micros = min(Int(((interval - whole) * 1_000_000).rounded()), 999_999)
        return wholeSeconds(Date(timeIntervalSince1970: whole)) + "." + String(format: "%06d", micros) + "Z"
    }

    /// The newest of the cursor and the received stamps; never moves back. Normalised stamps are
    /// fixed width, so text order is time order.
    static func newest(_ current: String, _ received: [String?]) -> String {
        (received.compactMap { $0.flatMap(normalize) } + [current]).max() ?? current
    }

    /// The query value, `gt.<stamp>`.
    static func filter(_ stamp: String) -> String {
        "gt.\(normalize(stamp) ?? stamp)"
    }

    private static func offsetSeconds(_ zone: String?) -> Int {
        guard var zone, zone.uppercased() != "Z" else { return 0 }
        let sign = zone.first == "-" ? -1 : 1
        zone.removeFirst()
        let digits = zone.filter(\.isNumber)
        let hours = Int(digits.prefix(2)) ?? 0
        let minutes = Int(digits.dropFirst(2).prefix(2)) ?? 0
        return sign * (hours * 3600 + minutes * 60)
    }

    private static func wholeSeconds(_ date: Date) -> String {
        let parts = utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(
            format: "%04d-%02d-%02dT%02d:%02d:%02d",
            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0
        )
    }
}

/// What the social alerts remember between checks: the cursor and the keys already announced.
struct SocialAlertState: Codable, Equatable, Sendable {
    static let seenLimit = 300

    /// Nil until the first check, which sets it to "now" and announces nothing.
    var cursor: String?
    /// Newest last, at most `seenLimit`.
    var seen: [String] = []

    static func key(_ reaction: FeedReaction) -> String {
        "r|\(reaction.ownerID)|\(reaction.clientID)|\(reaction.reactorID)|\(reaction.emoji)"
    }

    static func key(_ comment: FeedComment) -> String {
        "c|\(comment.id)"
    }

    /// Adds keys, keeping the newest `seenLimit`.
    mutating func remember(_ keys: [String]) {
        let fresh = keys.filter { !seen.contains($0) }
        seen = Array((seen + fresh).suffix(Self.seenLimit))
    }
}

/// One check's result: what to post and the state to save first.
struct SocialAlertOutcome: Equatable {
    var messages: [String]
    var state: SocialAlertState
}

extension SocialAlerts {
    /// Drops rows already announced, groups the rest into at most one message per type and moves the
    /// cursor to the newest `created_at` received.
    static func check(
        reactions: [FeedReaction],
        comments: [FeedComment],
        state: SocialAlertState,
        names: [String: String]
    ) -> SocialAlertOutcome {
        var next = state
        let seen = Set(state.seen)
        let freshReactions = unique(reactions, skipping: seen, by: SocialAlertState.key)
        let freshComments = unique(comments, skipping: seen, by: SocialAlertState.key)
        let stamps = reactions.map(\.createdAtText) + comments.map(\.createdAtText)
        if let cursor = state.cursor {
            next.cursor = AlertStamp.newest(cursor, stamps)
        }
        next.remember(freshReactions.map(SocialAlertState.key) + freshComments.map(SocialAlertState.key))
        return SocialAlertOutcome(
            messages: messages(reactions: freshReactions, comments: freshComments, names: names),
            state: next
        )
    }

    /// The rows whose key isn't in `seen`, each key once.
    private static func unique<T>(_ rows: [T], skipping seen: Set<String>, by key: (T) -> String) -> [T] {
        var keys = seen
        return rows.filter { keys.insert(key($0)).inserted }
    }

    /// "Riku", "Riku and Anna", "Riku and 3 others": distinct people, newest first.
    static func people(_ ids: [(id: String, at: Date)], names: [String: String]) -> String {
        var order: [String] = []
        for item in ids.sorted(by: { $0.at > $1.at }) where !order.contains(item.id) {
            order.append(item.id)
        }
        let shown = order.map { names[$0] ?? "Someone" }
        switch shown.count {
        case 0: return "Someone"
        case 1: return shown[0]
        case 2: return "\(shown[0]) and \(shown[1])"
        default: return "\(shown[0]) and \(shown.count - 1) others"
        }
    }

    /// The read's label for one read, else "5 of your reads".
    static func reads(_ rows: [(ref: ReadRef, read: EmbeddedRead?)]) -> String {
        var refs: [ReadRef] = []
        for row in rows where !refs.contains(row.ref) {
            refs.append(row.ref)
        }
        if refs.count <= 1 {
            return rows.first?.read?.label ?? "your read"
        }
        return "\(refs.count) of your reads"
    }
}

/// At most one overtake notification per check: the first message, "(+2 more)".
enum OvertakeAlerts {
    static func capped(_ messages: [String]) -> [String] {
        guard let first = messages.first else { return [] }
        return messages.count == 1 ? [first] : ["\(first) (+\(messages.count - 1) more)"]
    }
}
