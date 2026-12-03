import CryptoKit
import Foundation

/// "Set up from your phone": the Yorin Android TV app shows a QR code with
/// `yorin-transfer://<ip>:<port>?t=<token>&k=<base64url key>&v=1`; the phone posts one payload to
/// `http://<ip>:<port>/transfer`, sealed with AES-256-GCM (`nonce || ciphertext || tag`, the token as associated
/// data) and the token in `X-Yorin-Token`. The Android side is `mihon.feature.transfer` in the Mihon fork.
public struct TVTransferInvite: Equatable, Sendable {
    public static let scheme = "yorin-transfer"
    public static let version = "1"
    public static let tokenHeader = "X-Yorin-Token"

    public var host: String
    public var port: Int
    public var token: String
    public var key: Data

    public init(host: String, port: Int, token: String, key: Data) {
        self.host = host
        self.port = port
        self.token = token
        self.key = key
    }

    /// Nil for anything that isn't a version-1 Yorin transfer code.
    public init?(_ text: String) {
        guard let components = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme == Self.scheme,
              let host = components.host, !host.isEmpty,
              let port = components.port, (1 ... 65535).contains(port)
        else { return nil }
        let query = Dictionary(
            (components.queryItems ?? []).compactMap { item in item.value.map { (item.name, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
        guard query["v"] == Self.version,
              let token = query["t"], !token.isEmpty,
              let key = query["k"].flatMap(Data.init(base64URL:)), key.count == 32
        else { return nil }
        self.init(host: host, port: port, token: token, key: key)
    }

    public var endpoint: URL? {
        URL(string: "http://\(host):\(port)/transfer")
    }

    public func seal(_ plain: Data) throws -> Data {
        try TVTransferCrypto.seal(plain, key: key, token: token)
    }
}

public enum TVTransferCrypto {
    static func aad(_ token: String) -> Data {
        Data("yorin-transfer/v1:\(token)".utf8)
    }

    public static func seal(_ plain: Data, key: Data, token: String, nonce: AES.GCM.Nonce = AES.GCM.Nonce()) throws -> Data {
        let box = try AES.GCM.seal(plain, using: SymmetricKey(data: key), nonce: nonce, authenticating: aad(token))
        guard let combined = box.combined else { throw CryptoKitError.incorrectParameterSize }
        return combined
    }

    public static func open(_ sealed: Data, key: Data, token: String) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: SymmetricKey(data: key), authenticating: aad(token))
    }
}

/// The payload, as the Android app's `TransferPayload` (same JSON names; fields only get added).
public struct TVTransferPayload: Codable, Equatable, Sendable {
    public var v = 1
    public var from = "ios"
    public var device: String
    /// The full backup (gzipped `.tachibk`), base64.
    public var backup: String?
    /// iOS backups carry no Android app settings.
    public var settings = false
    public var trackers: [TVTransferTracker]
    public var addons: [TVTransferAddon]
    /// Trackers whose login can't move to the TV (log in there).
    public var needsLogin: [String]
    /// Manga sources by id: the TV installs the Android extension that carries the same source id.
    public var mangaSources: [TVTransferMangaSource]
    public var mediaSourceRepos: [TVTransferMediaRepo]
    /// Anime / video JS sources, with their settings; the TV downloads them from their repos.
    public var mediaSources: [TVTransferMediaSource]
    /// What has no Android counterpart, for the TV's summary.
    public var skipped: [String]

    public init(
        device: String,
        backup: Data?,
        trackers: [TVTransferTracker],
        addons: [TVTransferAddon],
        needsLogin: [String],
        mangaSources: [TVTransferMangaSource] = [],
        mediaSourceRepos: [TVTransferMediaRepo] = [],
        mediaSources: [TVTransferMediaSource] = [],
        skipped: [String] = []
    ) {
        self.device = device
        self.backup = backup?.base64EncodedString()
        self.trackers = trackers
        self.addons = addons
        self.needsLogin = needsLogin
        self.mangaSources = mangaSources
        self.mediaSourceRepos = mediaSourceRepos
        self.mediaSources = mediaSources
        self.skipped = skipped
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(self)
    }
}

/// A tracker login. `expiresAt` in milliseconds since 1970; `createdAt` and `expiresIn` in seconds.
public struct TVTransferTracker: Codable, Equatable, Sendable {
    /// "anilist", "kitsu", "mangaupdates", "trakt", "simkl".
    public var id: String
    public var accessToken: String
    public var refreshToken: String?
    public var expiresAt: Int64?
    public var createdAt: Int64?
    public var expiresIn: Int64?
    public var tokenType: String?
    public var userId: String?
    public var userName: String?
    public var redirect: String?

    public init(
        id: String,
        accessToken: String,
        refreshToken: String? = nil,
        expiresAt: Int64? = nil,
        createdAt: Int64? = nil,
        expiresIn: Int64? = nil,
        tokenType: String? = nil,
        userId: String? = nil,
        userName: String? = nil,
        redirect: String? = nil
    ) {
        self.id = id
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.createdAt = createdAt
        self.expiresIn = expiresIn
        self.tokenType = tokenType
        self.userId = userId
        self.userName = userName
        self.redirect = redirect
    }
}

/// A Stremio add-on, in the user's order, with its "Use for anime" switch.
public struct TVTransferAddon: Codable, Equatable, Sendable {
    public var url: String
    /// The manifest JSON as fetched.
    public var manifest: String
    public var enabled: Bool
    public var animeUse: Bool?

    public init(url: String, manifest: String, enabled: Bool, animeUse: Bool? = nil) {
        self.url = url
        self.manifest = manifest
        self.enabled = enabled
        self.animeUse = animeUse
    }
}

public struct TVTransferMangaSource: Codable, Equatable, Sendable {
    public var id: Int64
    public var name: String

    public init(id: Int64, name: String) {
        self.id = id
        self.name = name
    }
}

public struct TVTransferMediaRepo: Codable, Equatable, Sendable {
    public var url: String
    public var name: String
    public var kind: String
    public var signingKey: String?

    public init(url: String, name: String, kind: String, signingKey: String? = nil) {
        self.url = url
        self.name = name
        self.kind = kind
        self.signingKey = signingKey
    }
}

/// A setting's value as JSON text; secret ones stay encrypted on the TV.
public struct TVTransferSetting: Codable, Equatable, Sendable {
    public var key: String
    public var value: String
    public var secret: Bool

    public init(key: String, value: String, secret: Bool) {
        self.key = key
        self.value = value
        self.secret = secret
    }
}

public struct TVTransferMediaSource: Codable, Equatable, Sendable {
    public var sourceId: Int64
    /// The source's id in its repo.
    public var key: String
    public var name: String
    public var repoUrl: String
    public var settings: [TVTransferSetting]

    public init(sourceId: Int64, key: String, name: String, repoUrl: String, settings: [TVTransferSetting]) {
        self.sourceId = sourceId
        self.key = key
        self.name = name
        self.repoUrl = repoUrl
        self.settings = settings
    }
}

extension Data {
    init?(base64URL text: String) {
        var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 = base64.trimmingCharacters(in: CharacterSet(charactersIn: "="))
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        self.init(base64Encoded: base64)
    }
}
