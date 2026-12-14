import Foundation
import MangaData
import NovelCore
import Observation
import os

/// A book server (an OPDS catalog) as stored in `UserDefaults`. No secret is in it: the password (or Kavita's API key)
/// lives in the Keychain, and a backup never holds either.
struct BookServer: Codable, Hashable, Identifiable, Sendable {
    enum Preset: String, Codable, CaseIterable, Identifiable, Sendable {
        case calibreWeb
        case kavita
        case komga
        case standardEbooks
        case other

        var id: String {
            rawValue
        }

        var title: String {
            switch self {
            case .calibreWeb: "Calibre-Web"
            case .kavita: "Kavita"
            case .komga: "Komga"
            case .standardEbooks: "Standard Ebooks"
            case .other: "Other"
            }
        }

        var symbol: String {
            switch self {
            case .calibreWeb: "books.vertical.fill"
            case .kavita: "square.stack.3d.up.fill"
            case .komga: "server.rack"
            case .standardEbooks: "text.book.closed.fill"
            case .other: "network"
            }
        }

        /// What the address field asks for.
        var addressPrompt: String {
            switch self {
            case .calibreWeb: "https://books.example:8083"
            case .kavita: "https://kavita.example"
            case .komga: "https://komga.example"
            case .standardEbooks: "https://standardebooks.org/feeds/opds"
            case .other: "https://books.example/opds"
            }
        }

        var needsAddress: Bool {
            self != .standardEbooks
        }

        var userLabel: String {
            self == .standardEbooks ? "Patrons Circle e-mail" : "Username"
        }

        var hasUser: Bool {
            self != .kavita
        }

        /// The secret field: a password, Kavita's API key, or none (Standard Ebooks signs in with the e-mail alone).
        var secretLabel: String? {
            switch self {
            case .kavita: "API key"
            case .standardEbooks: nil
            default: "Password"
            }
        }

        var help: String {
            switch self {
            case .calibreWeb: "The address of your Calibre-Web. Yorin adds /opds."
            case .kavita: "The address of your Kavita and the API key from your account's OPDS settings."
            case .komga: "The address of your Komga. Yorin adds /opds/v1.2/catalog."
            case .standardEbooks: "Standard Ebooks' catalog is for Patrons Circle members: enter your e-mail."
            case .other: "The address of the catalog's start page."
            }
        }
    }

    var sourceID: Int64
    var preset: Preset
    var name: String
    /// The address as saved: trimmed, no trailing slash. A Kavita server's has no key.
    var address: String
    var userName: String
    var addedAt: Int64

    var id: Int64 {
        sourceID
    }

    static let standardEbooksStart = "https://standardebooks.org/feeds/opds"

    /// The catalog's start page. Kavita's holds its API key, which the Keychain keeps.
    func startURL(secret: String) -> String {
        Self.startURL(preset: preset, address: address, secret: secret)
    }

    static func startURL(preset: Preset, address: String, secret: String) -> String {
        switch preset {
        case .calibreWeb: address + "/opds"
        case .kavita: "\(address)/api/opds/\(secret)"
        case .komga: address + "/opds/v1.2/catalog"
        case .standardEbooks: standardEbooksStart
        case .other: address
        }
    }

    /// `md5("opds/" + start page + "/" + user)`.
    static func makeSourceID(preset: Preset, address: String, user: String, secret: String) -> Int64 {
        NovelIDs.opdsSourceID(serverURL: startURL(preset: preset, address: address, secret: secret), user: user)
    }

    /// The address a person typed as one we can use: https assumed, no query or trailing slash. Nil when it is not
    /// a web address.
    static func normalizedAddress(_ text: String) -> String? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("://") {
            trimmed = "https://" + trimmed
        }
        guard var parts = URLComponents(string: trimmed), let scheme = parts.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = parts.host, !host.isEmpty
        else { return nil }
        parts.scheme = scheme
        parts.fragment = nil
        while parts.path.hasSuffix("/") {
            parts.path.removeLast()
        }
        return parts.string
    }
}

/// The saved book servers and their secrets.
@MainActor
@Observable
final class BookServerStore {
    private(set) var servers: [BookServer] = []

    @ObservationIgnored private let defaults: UserDefaults
    private nonisolated static let key = "novel.bookServers"
    private static let logger = Logger(subsystem: "Tachiyomi", category: "book-servers")

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key), let list = try? JSONDecoder().decode(
            [BookServer].self,
            from: data
        ) {
            servers = list
        }
        register()
    }

    private static func secretKey(_ sourceID: Int64) -> String {
        "novel.book.secret.\(sourceID)"
    }

    /// The hosts of the saved servers, read from the saved list (usable off the main actor): they are never loaded
    /// through the browser.
    nonisolated static func hosts(defaults: UserDefaults = .standard) -> Set<String> {
        guard let data = defaults.data(forKey: key),
              let list = try? JSONDecoder().decode([BookServer].self, from: data) else { return [] }
        return Set(list.compactMap { URL(string: $0.address)?.host(percentEncoded: false)?.lowercased() })
    }

    func server(_ sourceID: Int64) -> BookServer? {
        servers.first { $0.sourceID == sourceID }
    }

    func secret(of server: BookServer) -> String {
        Keychain.get(Self.secretKey(server.sourceID)) ?? ""
    }

    /// A client for the server; credentials go only to its own origin.
    func client(for server: BookServer) -> BookCatalogClient {
        BookCatalogClient(
            startURL: server.startURL(secret: secret(of: server)),
            user: server.userName,
            password: server.preset == .kavita ? "" : secret(of: server)
        )
    }

    /// Adds a server, or replaces `replacing` (the edit sheet) when its address or user changed.
    @discardableResult
    func save(
        preset: BookServer.Preset,
        name: String,
        address: String,
        user: String,
        secret: String,
        replacing old: BookServer? = nil
    ) -> BookServer {
        let sourceID = BookServer.makeSourceID(preset: preset, address: address, user: user, secret: secret)
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        let record = BookServer(
            sourceID: sourceID,
            preset: preset,
            name: trimmedName.isEmpty ? Self.defaultName(preset: preset, address: address) : trimmedName,
            address: address,
            userName: user,
            addedAt: old?.addedAt ?? Int64(Date().timeIntervalSince1970 * 1000)
        )
        if let old, old.sourceID != sourceID {
            Keychain.set(nil, for: Self.secretKey(old.sourceID))
            servers.removeAll { $0.sourceID == old.sourceID }
        }
        Keychain.set(secret.isEmpty ? nil : secret, for: Self.secretKey(sourceID))
        if let index = servers.firstIndex(where: { $0.sourceID == sourceID }) {
            servers[index] = record
        } else {
            servers.append(record)
        }
        persist()
        Self.logger.info("Saved a \(preset.rawValue, privacy: .public) book server")
        return record
    }

    /// Forgets the server and its secret. Books already in the library stay.
    func remove(_ server: BookServer) {
        Keychain.set(nil, for: Self.secretKey(server.sourceID))
        servers.removeAll { $0.sourceID == server.sourceID }
        persist()
    }

    static func defaultName(preset: BookServer.Preset, address: String) -> String {
        if preset == .standardEbooks {
            return preset.title
        }
        let host = URL(string: address)?.host ?? address
        return preset == .other ? host : "\(preset.title) · \(host)"
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(servers) {
            defaults.set(data, forKey: Self.key)
        }
        register()
    }

    private func register() {
        NovelBookSources.register(servers.map(\.sourceID))
    }
}
