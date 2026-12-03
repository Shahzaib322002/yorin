import Foundation
import MangaData

public enum AccountError: LocalizedError, Equatable, Sendable {
    case signedOut
    case invalidResponse
    case http(status: Int, message: String)
    /// A QR sign-in code that ran out or was already used.
    case expired
    case used
    /// The closed beta: this account waits for approval (HTTP 403 `beta_waitlist`). Not a failure to show: the app
    /// shows the waitlist with an invite-code field and stops syncing until it's approved.
    case waitlist
    /// The account was refused for the beta (HTTP 403 `beta_blocked`).
    case betaBlocked

    /// The beta status a refusal stands for.
    public var betaStatus: BetaStatus? {
        switch self {
        case .waitlist: .waitlist
        case .betaBlocked: .blocked
        default: nil
        }
    }

    public var errorDescription: String? {
        switch self {
        case .signedOut: "You're signed out of your Yorin account."
        case .invalidResponse: "Yorin's server sent something unexpected."
        case let .http(status, message): message.isEmpty ? "Yorin's server said \(status)." : message
        case .expired: "That code has expired. Show a new one on the other device."
        case .used: "That code was already used."
        case .waitlist: "This account is on the Yorin beta waitlist."
        case .betaBlocked: "Sync isn't available for this account."
        }
    }
}

/// `profiles` (`contracts/fixtures/sync/README.md`, "Profile and device").
public struct AccountProfile: Sendable, Equatable, Codable {
    public var displayName: String
    public var avatarURL: String?
    public var friendCode: String
    public var shareActivity: Bool

    public init(displayName: String, avatarURL: String? = nil, friendCode: String, shareActivity: Bool = false) {
        self.displayName = displayName
        self.avatarURL = avatarURL
        self.friendCode = friendCode
        self.shareActivity = shareActivity
    }

    init(json: [String: CloudJSON]) {
        displayName = json["display_name"]?.string ?? ""
        avatarURL = json["avatar_url"]?.string
        friendCode = json["friend_code"]?.string ?? ""
        shareActivity = json["share_activity"]?.bool ?? false
    }
}

/// The `platform` a device reports.
public enum AccountPlatform: String, Sendable, CaseIterable {
    case ios, android, tv, desktop

    public var systemImage: String {
        switch self {
        case .ios: "iphone"
        case .android: "smartphone"
        case .tv: "tv"
        case .desktop: "desktopcomputer"
        }
    }

    public var title: String {
        switch self {
        case .ios: "iOS"
        case .android: "Android"
        case .tv: "Android TV"
        case .desktop: "Desktop"
        }
    }
}

public struct AccountDevice: Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var platform: String
    public var appVersion: String
    public var lastSeen: Date?

    public init(id: String, name: String, platform: String, appVersion: String, lastSeen: Date?) {
        self.id = id
        self.name = name
        self.platform = platform
        self.appVersion = appVersion
        self.lastSeen = lastSeen
    }

    init?(json: [String: CloudJSON]) {
        guard let id = json["id"]?.string else { return nil }
        self.id = id.lowercased()
        name = json["name"]?.string ?? ""
        platform = json["platform"]?.string ?? ""
        appVersion = json["app_version"]?.string ?? ""
        lastSeen = json["last_seen"]?.string.flatMap(CloudTime.parse).map(Date.init(millis:))
    }
}

/// A row of `friend_list()`: a friend, or a request either way.
public struct AccountFriend: Sendable, Identifiable, Equatable {
    public var userID: String
    public var displayName: String
    public var avatarURL: String?
    /// `pending` or `accepted`.
    public var status: String
    /// They asked me.
    public var incoming: Bool
    public var createdAt: Date?

    public var id: String {
        userID
    }

    public var isFriend: Bool {
        status == "accepted"
    }

    public init(
        userID: String,
        displayName: String,
        avatarURL: String? = nil,
        status: String,
        incoming: Bool,
        createdAt: Date? = nil
    ) {
        self.userID = userID
        self.displayName = displayName
        self.avatarURL = avatarURL
        self.status = status
        self.incoming = incoming
        self.createdAt = createdAt
    }

    init?(json: [String: CloudJSON]) {
        guard let id = json["user_id"]?.string else { return nil }
        userID = id
        displayName = json["display_name"]?.string ?? ""
        avatarURL = json["avatar_url"]?.string
        status = json["status"]?.string ?? "pending"
        incoming = json["incoming"]?.bool ?? false
        createdAt = json["created_at"]?.string.flatMap(CloudTime.parse).map(Date.init(millis:))
    }
}

/// What `request_friend` answered.
/// The closed beta (`contracts/fixtures/sync/README.md`, "Closed beta"): only approved accounts sync or use friends.
public enum BetaStatus: String, Sendable {
    case approved, waitlist, blocked
}

/// What `redeem_invite` answered.
public enum InviteResult: String, Sendable {
    case approved, invalid, expired, blocked
    case usedUp = "used_up"

    /// What to tell the user.
    public var message: String {
        switch self {
        case .approved: "You're in. Your library starts syncing now."
        case .invalid: "That code doesn't exist. Check it and try again."
        case .expired: "That code has expired."
        case .usedUp: "That code has been used up."
        case .blocked: "Sync isn't available for this account."
        }
    }
}

public enum FriendRequestResult: String, Sendable {
    case requested, accepted
    case notFound = "not_found"
    case `self`
}

/// A title in a recommendation or a feed event: `{title, cover, item_key, external_ids, source_id, url}`.
public struct SharedTitle: Sendable, Hashable, Codable {
    public var title: String
    public var cover: String?
    public var itemKey: String
    public var externalIDs: [String: String]
    /// The source's decimal id, as a string (64-bit ids don't survive JSON numbers in JavaScript).
    public var sourceID: Int64?
    public var url: String?

    public init(
        title: String,
        cover: String? = nil,
        itemKey: String,
        externalIDs: [String: String] = [:],
        sourceID: Int64? = nil,
        url: String? = nil
    ) {
        self.title = title
        self.cover = cover
        self.itemKey = itemKey
        self.externalIDs = externalIDs
        self.sourceID = sourceID
        self.url = url
    }

    public init(json: [String: CloudJSON]) {
        title = json["title"]?.string ?? ""
        cover = json["cover"]?.string
        itemKey = json["item_key"]?.string ?? ""
        var ids: [String: String] = [:]
        for (key, value) in json["external_ids"]?.object ?? [:] {
            if let text = value.string ?? value.int64.map(String.init) {
                ids[key] = text
            }
        }
        externalIDs = ids
        sourceID = json["source_id"].flatMap { $0.string.flatMap(Int64.init) ?? $0.int64 }
        url = json["url"]?.string
        if sourceID == nil || url == nil, let parsed = CloudKeys.parseItem(itemKey) {
            sourceID = sourceID ?? parsed.source
            url = url ?? parsed.url
        }
    }

    public var json: CloudJSON {
        .object([
            "title": .string(title),
            "cover": .optional(cover),
            "item_key": .string(itemKey),
            "external_ids": .object(externalIDs.mapValues(CloudJSON.string)),
            "source_id": .optional(sourceID.map(String.init)),
            "url": .optional(url),
        ])
    }

    /// Manga keys start with `manga:`.
    public var isManga: Bool {
        itemKey.hasPrefix("manga:")
    }
}

public struct AccountRecommendation: Sendable, Identifiable, Equatable {
    public var id: String
    public var sender: String
    public var recipient: String
    /// `manga`, `anime`, `movie` or `tv`.
    public var kind: String
    public var item: SharedTitle
    public var note: String
    public var seen: Bool
    public var createdAt: Date?

    public init(
        id: String,
        sender: String,
        recipient: String,
        kind: String,
        item: SharedTitle,
        note: String = "",
        seen: Bool = false,
        createdAt: Date? = nil
    ) {
        self.id = id
        self.sender = sender
        self.recipient = recipient
        self.kind = kind
        self.item = item
        self.note = note
        self.seen = seen
        self.createdAt = createdAt
    }

    init?(json: [String: CloudJSON]) {
        guard let id = json["id"]?.string else { return nil }
        self.id = id
        sender = json["sender"]?.string ?? ""
        recipient = json["recipient"]?.string ?? ""
        kind = json["kind"]?.string ?? "manga"
        item = SharedTitle(json: json["item"]?.object ?? [:])
        note = json["note"]?.string ?? ""
        seen = json["seen"]?.bool ?? false
        createdAt = json["created_at"]?.string.flatMap(CloudTime.parse).map(Date.init(millis:))
    }
}

/// A feed event: `added`, `finished`, `started` or `rated`.
public struct AccountActivity: Sendable, Identifiable, Equatable {
    public var id: String
    public var userID: String
    public var kind: String
    public var item: SharedTitle
    public var createdAt: Date?

    init?(json: [String: CloudJSON]) {
        guard let id = json["id"]?.string else { return nil }
        self.id = id
        userID = json["user_id"]?.string ?? ""
        kind = json["kind"]?.string ?? "added"
        item = SharedTitle(json: json["item"]?.object ?? [:])
        createdAt = json["created_at"]?.string.flatMap(CloudTime.parse).map(Date.init(millis:))
    }

    public init(id: String, userID: String, kind: String, item: SharedTitle, createdAt: Date? = nil) {
        self.id = id
        self.userID = userID
        self.kind = kind
        self.item = item
        self.createdAt = createdAt
    }
}

/// What the new device shows: the code for its QR (`yorin://login?code=`) and the 4-digit pair code.
public struct DeviceLoginStart: Sendable, Equatable {
    public var code: String
    public var pairCode: String
    public var expiresAt: Date

    public init(code: String, pairCode: String, expiresAt: Date) {
        self.code = code
        self.pairCode = pairCode
        self.expiresAt = expiresAt
    }

    /// The QR code's text.
    public var link: String {
        var components = URLComponents()
        components.scheme = AccountConfig.redirectScheme
        components.host = "login"
        components.queryItems = [URLQueryItem(name: "code", value: code)]
        return components.string ?? "yorin://login?code=\(code)"
    }

    /// The code in a `yorin://login?code=` link (scanned or opened); nil for anything else.
    public static func code(from text: String) -> String? {
        guard let components = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme?.lowercased() == AccountConfig.redirectScheme,
              components.host?.lowercased() == "login",
              let code = components.queryItems?.first(where: { $0.name == "code" })?.value,
              (20 ... 64).contains(code.count)
        else { return nil }
        return code
    }
}

public enum DeviceLoginPoll: Sendable, Equatable {
    case pending
    case expired
    case approved(tokenHash: String)
}

/// What approving answered: which device to check the pair code on.
public struct DeviceLoginApproval: Sendable, Equatable {
    public var deviceName: String
    public var platform: String
    public var pairCode: String?

    public init(deviceName: String, platform: String, pairCode: String?) {
        self.deviceName = deviceName
        self.platform = platform
        self.pairCode = pairCode
    }
}

public extension Date {
    init(millis: Millis) {
        self.init(timeIntervalSince1970: TimeInterval(millis) / 1000)
    }

    var millis: Millis {
        Millis((timeIntervalSince1970 * 1000).rounded())
    }
}
