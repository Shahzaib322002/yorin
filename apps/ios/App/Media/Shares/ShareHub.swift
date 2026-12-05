import Foundation
import MangaData
import MediaCore
import Observation
import os

/// A shared folder as stored in `UserDefaults` (no secrets: the password lives in the Keychain).
struct ShareRecord: Codable, Hashable, Identifiable, Sendable {
    var sourceID: Int64
    var kind: ShareKind
    var name: String
    /// WebDAV: the normalised base URL. SMB: `smb://host[:port]/share[/folder]`.
    var url: String
    var userName: String
    var addedAt: Int64

    var id: Int64 {
        sourceID
    }

    /// Host and path, without the scheme.
    var location: String {
        let rest = url.range(of: "://").map { String(url[$0.upperBound...]) } ?? url
        return ShareURL.decodePercent(rest)
    }

    /// "WebDAV · host/path · user".
    var subtitle: String {
        [kind.name, location, userName].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Shared folders (`docs/MEDIA_SERVERS.md`, Part 2): WebDAV and SMB shares from a NAS or a PC. Each share is one
/// synthetic media source (`ShareURL.sourceID`); a video file is a movie-like title with one episode whose `url` is
/// the file's path in the share. WebDAV plays the server URL with a Basic auth header; SMB plays through the loopback
/// bridge (`SMBBridge`).
@MainActor
@Observable
final class ShareHub {
    private enum Keys {
        static let shares = "media.shares"
    }

    private(set) var shares: [ShareRecord] = []

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let http: any MediaHTTP
    private static let logger = Logger(subsystem: "Tachiyomi", category: "shares")

    /// The app's hub, for the show page and the player.
    weak static var current: ShareHub?

    init(defaults: UserDefaults = .standard, http: (any MediaHTTP)? = nil) {
        self.defaults = defaults
        self.http = http ?? URLSessionMediaHTTP(session: Self.session)
        defer { Self.current = self }
        if let data = defaults.data(forKey: Keys.shares),
           let list = try? JSONDecoder().decode([ShareRecord].self, from: data) {
            shares = list
        }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.httpCookieStorage = nil
        return URLSession(configuration: config)
    }()

    private static func passwordKey(_ sourceID: Int64) -> String {
        "share.password.\(sourceID)"
    }

    private func save() {
        if let data = try? JSONEncoder().encode(shares) {
            defaults.set(data, forKey: Keys.shares)
        }
    }

    func share(_ sourceID: Int64) -> ShareRecord? {
        shares.first { $0.sourceID == sourceID }
    }

    func isShare(_ sourceID: Int64) -> Bool {
        share(sourceID) != nil
    }

    /// False when a share with an account lost its password (add it again).
    func hasPassword(_ share: ShareRecord) -> Bool {
        share.userName.isEmpty || Keychain.get(Self.passwordKey(share.sourceID)) != nil
    }

    /// What a share can do, whatever its protocol; throws when it was removed or its password is gone.
    func browser(_ sourceID: Int64) throws -> ShareBrowser {
        guard let share = share(sourceID) else { throw ShareHubError.removed }
        let password = Keychain.get(Self.passwordKey(sourceID))
        if password == nil, !share.userName.isEmpty {
            throw ShareHubError.passwordMissing(share.name)
        }
        return try ShareBrowser(record: share, password: password ?? "", http: http)
    }

    /// Checks the share (lists its top folder with these details) and adds it, or updates its password.
    @discardableResult
    func add(kind: ShareKind, address: String, username: String, password: String) async throws -> ShareRecord {
        let user = username.trimmingCharacters(in: .whitespaces)
        let url: String
        switch kind {
        case .webdav:
            guard let base = ShareURL.normalizeWebDAV(address) else { throw ShareError.invalidAddress }
            url = base
        case .smb:
            guard let smb = ShareURL.normalizeSMB(address) else { throw ShareError.invalidAddress }
            url = smb.url
        }
        let sourceID = ShareURL.sourceID(kind: kind, url: url, user: user)
        let record = ShareRecord(
            sourceID: sourceID,
            kind: kind,
            name: ShareURL.shareName(url),
            url: url,
            userName: user,
            addedAt: Int64(Date().timeIntervalSince1970 * 1000)
        )
        _ = try await ShareBrowser(record: record, password: password, http: http).list("/")
        Keychain.set(user.isEmpty && password.isEmpty ? nil : password, for: Self.passwordKey(sourceID))
        if let index = shares.firstIndex(where: { $0.sourceID == sourceID }) {
            shares[index] = record
        } else {
            shares.append(record)
        }
        save()
        Self.logger.info("Added a \(kind.name, privacy: .public) share")
        return record
    }

    /// Forgets the share and its password. Titles in the library stay.
    func remove(_ share: ShareRecord) {
        Keychain.set(nil, for: Self.passwordKey(share.sourceID))
        shares.removeAll { $0.sourceID == share.sourceID }
        save()
    }

    /// The stream loader for a share's titles (episode url = the file's path).
    nonisolated static func loader(_ browser: ShareBrowser) -> MediaPlaybackBuilder.StreamLoader {
        { path, _ in try await browser.streams(path: path) }
    }
}

enum ShareHubError: LocalizedError {
    case removed
    case passwordMissing(String)

    var errorDescription: String? {
        switch self {
        case .removed: "This shared folder was removed. Add it again in Sources › Your servers & folders."
        case let .passwordMissing(name): "Add \(name) again in Sources › Your servers & folders: its password is gone."
        }
    }
}

/// One share's listings and streams. A value: safe to hand to the player's loader.
struct ShareBrowser: Sendable {
    let record: ShareRecord
    private let webdav: WebDAVClient?
    private let smb: SMBAccount?

    init(record: ShareRecord, password: String, http: any MediaHTTP) throws {
        self.record = record
        switch record.kind {
        case .webdav:
            webdav = WebDAVClient(http: http, base: record.url, user: record.userName, password: password)
            smb = nil
        case .smb:
            guard let address = ShareURL.normalizeSMB(record.url) else { throw ShareError.invalidAddress }
            webdav = nil
            smb = SMBAccount(address: address, user: record.userName, password: password)
        }
    }

    /// A folder's folders and video files, folders first.
    func list(_ path: String) async throws -> [ShareEntry] {
        if let webdav {
            return try await webdav.list(path)
        }
        guard let smb else { return [] }
        return try await SMBSessions.shared.session(smb).list(path)
    }

    /// The file's stream, with the subtitles next to it (best effort: one listing of its folder).
    func streams(path: String) async throws -> [MediaStream] {
        let name = ShareListing.lastSegment(path)
        let sibling = try? await list(ShareListing.parentPath(path)).first { !$0.folder && $0.path == path }
        let entry = sibling ?? ShareEntry(name: name, path: path, folder: false, size: nil)
        if let webdav {
            return [webdav.stream(entry)]
        }
        guard let smb else { return [] }
        let bridge = SMBBridge.shared
        let url = try await bridge.url(account: smb, path: path)
        var subtitles: [(ShareSubtitle, String)] = []
        for sub in entry.subtitles {
            try await subtitles.append((sub, bridge.url(account: smb, path: sub.path)))
        }
        return [ShareStreams.stream(url: url, name: name, headers: [:], subtitles: subtitles)]
    }
}
