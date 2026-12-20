import Foundation
import MangaCore
import Observation
import os
import SourceRuntime

/// A Suwayomi server as stored in `UserDefaults` (no secrets: the password lives in the Keychain). Its sources are
/// remembered too, so library titles from it keep their source while the server is offline.
struct SuwayomiServerRecord: Codable, Hashable, Identifiable, Sendable {
    var serverID: Int64
    var name: String
    var url: String
    var userName: String
    var addedAt: Int64
    var sources: [SuwayomiSourceInfo]
    /// The Yorin server connection (`YorinServerRecord.serverID`) that added this record; its URL carries no token
    /// (the connection's Keychain token is added when the client is built).
    var managedBy: Int64?

    var id: Int64 {
        serverID
    }

    /// Host and path, without the scheme.
    var location: String {
        url.range(of: "://").map { String(url[$0.upperBound...]) } ?? url
    }

    /// "Suwayomi · host · user".
    var subtitle: String {
        ["Suwayomi", location, userName].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Suwayomi servers (`docs/SUWAYOMI.md`): the user's own Suwayomi-Server runs the Android (Tachiyomi) extensions, and
/// each of its installed sources becomes a normal manga source here (`SuwayomiSource`), so browsing, the library,
/// updates and the reader work as for any other source. Only the user's server is contacted.
@MainActor
@Observable
final class SuwayomiHub {
    private enum Keys {
        static let servers = "manga.suwayomi.servers"
    }

    /// The setup guide on the website.
    static let guideURL = URL(string: "https://yorin.app/guides/suwayomi")!
    /// The one plain sentence the add screen and the Sources card show.
    static let explainer = "Android extensions can't run on iPhone directly, so they run on a Suwayomi server you host."

    private(set) var servers: [SuwayomiServerRecord] = []
    /// Called after the server list or a server's sources change (the app re-reads its sources).
    @ObservationIgnored var onChange: (@MainActor () async -> Void)?

    /// The base a managed record's client really talks to (its token is in the Keychain, never in the record).
    @ObservationIgnored var managedBase: ((SuwayomiServerRecord) -> String?)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let transport: any SuwayomiTransport
    private static let logger = Logger(subsystem: "Tachiyomi", category: "suwayomi")

    init(defaults: UserDefaults = .standard, transport: (any SuwayomiTransport)? = nil) {
        self.defaults = defaults
        self.transport = transport ?? URLSessionSuwayomiTransport()
        if let data = defaults.data(forKey: Keys.servers),
           let list = try? JSONDecoder().decode([SuwayomiServerRecord].self, from: data) {
            servers = list
        }
        updateImageAuth()
    }

    /// Covers are loaded by URL only; tell the cover loader which servers need which header.
    private func updateImageAuth() {
        var headers: [String: String] = [:]
        for server in servers {
            let password = Keychain.get(Self.passwordKey(server.serverID)) ?? ""
            if let header = SuwayomiRules.authHeader(user: server.userName, password: password) {
                headers[server.url] = header
            }
        }
        SuwayomiImageAuth.shared.set(headers)
    }

    private static func passwordKey(_ serverID: Int64) -> String {
        "suwayomi.password.\(serverID)"
    }

    private func save() {
        if let data = try? JSONEncoder().encode(servers) {
            defaults.set(data, forKey: Keys.servers)
        }
        updateImageAuth()
    }

    func server(_ serverID: Int64) -> SuwayomiServerRecord? {
        servers.first { $0.serverID == serverID }
    }

    /// False when a server with an account lost its password (add it again).
    func hasPassword(_ server: SuwayomiServerRecord) -> Bool {
        server.userName.isEmpty || Keychain.get(Self.passwordKey(server.serverID)) != nil
    }

    func client(_ server: SuwayomiServerRecord) -> SuwayomiClient {
        SuwayomiClient(
            base: managedBase?(server) ?? server.url,
            user: server.userName,
            password: Keychain.get(Self.passwordKey(server.serverID)) ?? "",
            transport: transport
        )
    }

    /// Every server's sources as `Source`s, from the remembered lists (no network).
    func sources() -> [any InstalledSource] {
        servers.flatMap { server in
            let client = client(server)
            return server.sources.map { info in
                SuwayomiSource(serverID: server.serverID, serverName: server.name, info: info, client: client)
            }
        }
    }

    /// Asks the server who it is with these details, without saving anything (Test connection).
    func test(address: String, username: String, password: String) async throws -> SuwayomiAbout {
        guard let url = SuwayomiRules.normalizeURL(address) else { throw SuwayomiError.invalidAddress }
        let user = username.trimmingCharacters(in: .whitespaces)
        return try await SuwayomiClient(base: url, user: user, password: password, transport: transport).about()
    }

    /// Checks the server, reads its sources and adds it (or updates its name, password and sources).
    @discardableResult
    func add(name: String, address: String, username: String, password: String) async throws
        -> SuwayomiServerRecord {
        guard let url = SuwayomiRules.normalizeURL(address) else { throw SuwayomiError.invalidAddress }
        let user = username.trimmingCharacters(in: .whitespaces)
        let client = SuwayomiClient(base: url, user: user, password: password, transport: transport)
        _ = try await client.about()
        let sources = try await client.sources()
        let serverID = SuwayomiRules.serverID(url: url, user: user)
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = SuwayomiServerRecord(
            serverID: serverID,
            name: trimmed.isEmpty ? (URL(string: url)?.host ?? "Suwayomi") : trimmed,
            url: url,
            userName: user,
            addedAt: Int64(Date().timeIntervalSince1970 * 1000),
            sources: sources
        )
        Keychain.set(user.isEmpty ? nil : password, for: Self.passwordKey(serverID))
        if let index = servers.firstIndex(where: { $0.serverID == serverID }) {
            servers[index] = record
        } else {
            servers.append(record)
        }
        save()
        Self.logger.info("Added a Suwayomi server with \(sources.count) sources")
        await onChange?()
        return record
    }

    /// Adds or updates the Suwayomi side of a Yorin server connection: `url` is token-free (it is shown and stored),
    /// `base` is the one the requests use, and `serverID` is set by the caller so it never contains the token.
    @discardableResult
    func addManaged(serverID: Int64, name: String, url: String, base: String, managedBy: Int64) async throws
        -> SuwayomiServerRecord {
        let sources = try await SuwayomiClient(base: base, user: "", password: "", transport: transport).sources()
        let record = SuwayomiServerRecord(
            serverID: serverID, name: name, url: url, userName: "",
            addedAt: Int64(Date().timeIntervalSince1970 * 1000), sources: sources, managedBy: managedBy
        )
        if let index = servers.firstIndex(where: { $0.serverID == serverID }) {
            servers[index] = record
        } else {
            servers.append(record)
        }
        save()
        await onChange?()
        return record
    }

    /// Re-reads a server's installed sources (after installing or removing extensions there).
    func refreshSources(_ serverID: Int64) async throws {
        guard let server = server(serverID) else { throw SuwayomiError.removed }
        let sources = try await client(server).sources()
        guard let index = servers.firstIndex(where: { $0.serverID == serverID }) else { return }
        if servers[index].sources != sources {
            servers[index].sources = sources
            save()
            await onChange?()
        }
    }

    #if DEBUG
        /// `-uitest-yorin-server`: a managed record as if added, next to the others.
        func debugAppend(_ record: SuwayomiServerRecord) async {
            servers.removeAll { $0.serverID == record.serverID }
            servers.append(record)
            save()
            await onChange?()
        }

        /// `-uitest-servers`: a server as if added, without asking it anything.
        func debugSeed(_ record: SuwayomiServerRecord) async {
            servers = [record]
            save()
            await onChange?()
        }
    #endif

    /// Forgets the server and its password. Titles in the library stay (as a missing source until it's added again).
    func remove(_ server: SuwayomiServerRecord) async {
        Keychain.set(nil, for: Self.passwordKey(server.serverID))
        servers.removeAll { $0.serverID == server.serverID }
        save()
        await onChange?()
    }
}
