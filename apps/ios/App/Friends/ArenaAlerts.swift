import Foundation
import os
import UserNotifications

/// What this device remembers for v6 besides the ledger: finished weeks' boards, who was ahead at
/// the last check, and the newest reaction/comment already announced. Separate from the ledger so
/// an older ledger file keeps decoding.
struct ArenaSocialCache: Codable, Equatable, Sendable {
    var recapBoards: [Int: RecapBoards] = [:]
    var overtake = OvertakeState()
    /// The old millisecond cursor (before "No repeats"); a cache that still has it starts over
    /// quietly with `alerts`.
    var alertCursor: Date?
    /// The social alerts' cursor and seen keys; nil until the first check.
    var alerts: SocialAlertState?
}

/// One social cache per player, next to the ledgers.
struct ArenaSocialCacheStore: Sendable {
    let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? ArenaLedgerStore().directory
    }

    private func file(_ userID: String) -> URL {
        directory.appendingPathComponent("social-\(userID).json")
    }

    func load(_ userID: String) -> ArenaSocialCache {
        guard let data = try? Data(contentsOf: file(userID)),
              let cache = try? JSONDecoder().decode(ArenaSocialCache.self, from: data)
        else { return ArenaSocialCache() }
        return cache
    }

    func save(_ cache: ArenaSocialCache, _ userID: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(cache) {
            try? data.write(to: file(userID), options: .atomic)
        }
    }

    func clear(_ userID: String) {
        try? FileManager.default.removeItem(at: file(userID))
    }
}

/// The two Arena alert switches (README v6, "Notifications"), on by default.
enum ArenaAlertSettings {
    static let overtakeKey = "arena_alerts_overtake"
    static let socialKey = "arena_alerts_social"

    static func overtake(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: overtakeKey) as? Bool ?? true
    }

    static func social(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: socialKey) as? Bool ?? true
    }

    /// Hours between background refreshes the Arena asks for: 1 while a switch is on in a build
    /// with the Arena configured, else nil.
    static func backgroundHours(_ defaults: UserDefaults = .standard) -> Int? {
        guard FriendsConfig.current != nil, overtake(defaults) || social(defaults) else { return nil }
        return 1
    }
}

/// Reactions and comments on your reads as notification texts (README v6 §3).
enum SocialAlerts {
    static let commentPreview = 80

    /// At most one message for the reactions and one for the comments (README v6, "At most one
    /// notification per type per check").
    static func messages(reactions: [FeedReaction], comments: [FeedComment], names: [String: String]) -> [String] {
        var result: [String] = []
        if reactions.count == 1, let reaction = reactions.first {
            let who = names[reaction.reactorID] ?? "Someone"
            result.append("\(who) reacted \(reaction.emoji) to \(label(reaction.read))")
        } else if !reactions.isEmpty {
            let who = people(reactions.map { ($0.reactorID, $0.createdAt) }, names: names)
            result.append("\(who) reacted to \(reads(reactions.map { ($0.ref, $0.read) }))")
        }
        if comments.count == 1, let comment = comments.first {
            let who = names[comment.authorID] ?? "Someone"
            let body = comment.body.count > commentPreview
                ? String(comment.body.prefix(commentPreview)) + "…"
                : comment.body
            result.append("\(who) commented on \(label(comment.read)): “\(body)”")
        } else if !comments.isEmpty {
            let who = people(comments.map { ($0.authorID, $0.createdAt) }, names: names)
            result.append("\(who) commented on \(reads(comments.map { ($0.ref, $0.read) }))")
        }
        return result
    }

    private static func label(_ read: EmbeddedRead?) -> String {
        read?.label ?? "your read"
    }
}

/// Posts the Arena's local notifications.
enum ArenaNotifier {
    private static let logger = Logger(subsystem: "Tachiyomi", category: "friends")

    /// The prefix of every Arena notification's identifier; such alerts don't show in the foreground.
    static let idPrefix = "arena-"
    static let kindKey = "arenaKind"

    /// Whether a delivered notification is an Arena alert (overtake or social), which isn't shown
    /// as a banner while the app is open.
    static func isArenaAlert(identifier: String, userInfo: [AnyHashable: Any]) -> Bool {
        identifier.hasPrefix(idPrefix) || userInfo[kindKey] != nil
    }

    static func post(_ messages: [String], kind: String) async {
        let center = UNUserNotificationCenter.current()
        for (index, message) in messages.enumerated() {
            let content = UNMutableNotificationContent()
            content.title = "Reading Arena"
            content.body = message
            content.sound = .default
            content.userInfo = [kindKey: kind]
            let id = "\(idPrefix)\(kind)-\(Int(Date().timeIntervalSince1970))-\(index)"
            do {
                try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
            } catch {
                logger.error("Arena notification failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
