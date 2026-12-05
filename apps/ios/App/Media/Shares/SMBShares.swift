import Foundation
import MediaCore
import Network
import os
@preconcurrency import SMBClient

/// One SMB share account. The password stays in memory only while the app plays or browses; the description never
/// prints it.
struct SMBAccount: Sendable, Hashable, CustomStringConvertible {
    var host: String
    var port: Int
    var share: String
    /// The folder inside the share the user typed (`/` for the share's root).
    var root: String
    var user: String
    var password: String

    init(address: SMBAddress, user: String, password: String) {
        host = address.hostName
        port = address.port ?? 445
        share = address.share
        root = address.path
        self.user = user
        self.password = password
    }

    var description: String {
        "SMBAccount(\(host):\(port)/\(share), user \(user))"
    }

    /// A share path (`/Movies/A.mkv`, relative to the typed folder) as SMBClient's path inside the share.
    func remote(_ path: String) -> String {
        ShareListing.childPath(root, String(path.drop { $0 == "/" }))
            .split(separator: "/")
            .joined(separator: "/")
    }
}

/// One `SMBSession` per account, so browsing and playback share a connection.
actor SMBSessions {
    static let shared = SMBSessions()
    private var sessions: [SMBAccount: SMBSession] = [:]

    func session(_ account: SMBAccount) -> SMBSession {
        if let session = sessions[account] {
            return session
        }
        let session = SMBSession(account: account)
        sessions[account] = session
        return session
    }
}

/// A logged-in connection to one share. Every call goes through this actor (SMBClient isn't thread safe); a failed
/// call reconnects once before giving up.
actor SMBSession {
    private let account: SMBAccount
    private var client: SMBClient?
    private var readers: [String: FileReader] = [:]
    private var sizes: [String: UInt64] = [:]

    init(account: SMBAccount) {
        self.account = account
    }

    private func connected() async throws -> SMBClient {
        if let client {
            return client
        }
        let client = SMBClient(host: account.host, port: account.port)
        do {
            try await client.login(
                username: account.user.isEmpty ? nil : account.user,
                password: account.user.isEmpty && account.password.isEmpty ? nil : account.password
            )
            try await client.connectShare(account.share)
        } catch {
            throw Self.mapped(error, share: account.share)
        }
        self.client = client
        return client
    }

    /// Drops the connection (a broken one can't log off cleanly; the server times it out).
    private func reset() {
        client = nil
        readers = [:]
    }

    private func retrying<T: Sendable>(_ work: (SMBClient) async throws -> T) async throws -> T {
        do {
            return try await work(connected())
        } catch let error as ShareError where error == .unauthorized {
            throw error
        } catch {
            reset()
            do {
                return try await work(connected())
            } catch {
                throw Self.mapped(error, share: account.share)
            }
        }
    }

    /// A folder's folders and video files, with the shared rules applied.
    func list(_ path: String) async throws -> [ShareEntry] {
        let remote = account.remote(path)
        let files = try await retrying { try await $0.listDirectory(path: remote) }
        let raw = files.filter { $0.name != "." && $0.name != ".." && !($0.isHidden && !$0.isDirectory) }
            .map { ShareRawEntry(name: $0.name, folder: $0.isDirectory, size: $0.isDirectory ? nil : Int64($0.size)) }
        return ShareListing.build(folder: path, raw)
    }

    private func reader(_ path: String) async throws -> FileReader {
        if let reader = readers[path] {
            return reader
        }
        let reader = try await connected().fileReader(path: account.remote(path))
        readers[path] = reader
        return reader
    }

    func size(_ path: String) async throws -> UInt64 {
        if let size = sizes[path] {
            return size
        }
        let size = try await retrying { _ in try await reader(path).fileSize }
        sizes[path] = size
        return size
    }

    func read(_ path: String, offset: UInt64, length: UInt32) async throws -> Data {
        try await retrying { _ in try await reader(path).read(offset: offset, length: length) }
    }

    static func mapped(_ error: Error, share: String) -> Error {
        if error is ShareError {
            return error
        }
        guard let response = error as? ErrorResponse else { return error }
        switch NTStatus(response.header.status) {
        case .logonFailure, .accessDenied: return ShareError.unauthorized
        case .badNetworkName: return SMBShareMissing(share: share)
        case .objectNameNotFound, .objectPathNotFound: return ShareError.notFound
        default: return error
        }
    }
}

struct SMBShareMissing: LocalizedError {
    let share: String

    var errorDescription: String? {
        "The server has no share called \(share)"
    }
}

/// The byte-range bridge between SMB and the players: a loopback HTTP server that answers `GET`/`HEAD` with `Range`
/// from an SMB file. Each played file gets an unguessable token in its URL. iOS can close the listening socket while
/// the app is suspended, so every play checks the server answers first and restarts it when it doesn't.
final class SMBBridge: @unchecked Sendable {
    static let shared = SMBBridge()
    private static let logger = Logger(subsystem: "Tachiyomi", category: "smb-bridge")
    private static let chunk: UInt32 = 1 << 20

    private let queue = DispatchQueue(label: "app.yorin.smb-bridge")
    private let lock = NSLock()
    private var listener: NWListener?
    private var port: UInt16?
    private var files: [String: (account: SMBAccount, path: String)] = [:]

    /// A loopback URL that plays `path` from the share.
    func url(account: SMBAccount, path: String) async throws -> String {
        let port = try await running()
        let token = UUID().uuidString.lowercased()
        lock.withLock {
            if files.count > 500 {
                files.removeAll()
            }
            files[token] = (account, path)
        }
        return "http://127.0.0.1:\(port)/\(token)/\(ShareURL.encodeSegment(ShareListing.lastSegment(path)))"
    }

    /// The listening port, after checking the server still answers (restarting it when it doesn't).
    private func running() async throws -> UInt16 {
        if let port = lock.withLock({ self.port }), await Self.answers(port) {
            return port
        }
        return try await start()
    }

    private static func answers(_ port: UInt16) async -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/ping") else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1.5
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 1.5
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let response = try? await session.data(for: request).1 as? HTTPURLResponse
        return response?.statusCode == 204
    }

    private func start() async throws -> UInt16 {
        let old = lock.withLock { () -> NWListener? in
            let old = listener
            listener = nil
            port = nil
            return old
        }
        old?.cancel()
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            let once = Once()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let port = listener.port?.rawValue {
                        once.run { continuation.resume(returning: port) }
                    }
                case let .failed(error):
                    once.run { continuation.resume(throwing: error) }
                case .cancelled:
                    once.run { continuation.resume(throwing: CancellationError()) }
                default: break
                }
            }
            listener.start(queue: queue)
        }
        lock.withLock {
            self.listener = listener
            self.port = port
        }
        Self.logger.info("SMB bridge listening")
        return port
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        Task {
            guard let head = await Self.receiveHead(connection) else {
                connection.cancel()
                return
            }
            await self.serve(connection, head: head)
            connection.cancel()
        }
    }

    /// The request line and headers (up to 16 KB), or nil when the client went away.
    private static func receiveHead(_ connection: NWConnection) async -> String? {
        var buffer = Data()
        while buffer.count < 16384 {
            let chunk: Data? = await withCheckedContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, complete, error in
                    if let data, !data.isEmpty {
                        continuation.resume(returning: data)
                    } else {
                        continuation.resume(returning: complete || error != nil ? nil : Data())
                    }
                }
            }
            guard let chunk else { return nil }
            buffer.append(chunk)
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                return String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
            }
        }
        return nil
    }

    private func serve(_ connection: NWConnection, head: String) async {
        let lines = head.components(separatedBy: "\r\n")
        let request = lines.first?.split(separator: " ") ?? []
        guard request.count >= 2 else { return }
        let method = String(request[0])
        let target = String(request[1])
        if target == "/ping" {
            try? await Self.send(connection, Data("HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n".utf8))
            return
        }
        let token = target.split(separator: "/").first.map(String.init) ?? ""
        guard method == "GET" || method == "HEAD",
              let file = lock.withLock({ files[token] }) else {
            try? await Self.send(connection, Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8))
            return
        }
        let range = lines.dropFirst()
            .first { $0.lowercased().hasPrefix("range:") }
            .map { String($0.dropFirst(6)).trimmingCharacters(in: .whitespaces) }
        let session = await SMBSessions.shared.session(file.account)
        do {
            let size = try await session.size(file.path)
            guard let (start, end) = Self.byteRange(range, size: size) else {
                try await Self.send(connection, Data(
                    "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(size)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                        .utf8
                ))
                return
            }
            let length = size == 0 ? 0 : end - start + 1
            var header = range == nil ? "HTTP/1.1 200 OK\r\n" : "HTTP/1.1 206 Partial Content\r\n"
            header += "Content-Type: \(Self.contentType(file.path))\r\n"
            header += "Content-Length: \(length)\r\n"
            header += "Accept-Ranges: bytes\r\n"
            if range != nil {
                header += "Content-Range: bytes \(start)-\(end)/\(size)\r\n"
            }
            header += "Connection: close\r\n\r\n"
            try await Self.send(connection, Data(header.utf8))
            guard method == "GET" else { return }
            var offset = start
            while offset <= end, size > 0 {
                let want = UInt32(min(UInt64(Self.chunk), end - offset + 1))
                let data = try await session.read(file.path, offset: offset, length: want)
                guard !data.isEmpty else { break }
                try await Self.send(connection, data)
                offset += UInt64(data.count)
            }
        } catch {
            Self.logger.error("SMB bridge read failed: \(error.localizedDescription, privacy: .public)")
            try? await Self.send(connection, Data("HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8))
        }
    }

    /// `bytes=a-b`, `bytes=a-` or `bytes=-n` as an inclusive range inside `size`; the whole file without a header.
    static func byteRange(_ header: String?, size: UInt64) -> (UInt64, UInt64)? {
        guard let header else { return size == 0 ? (0, 0) : (0, size - 1) }
        guard header.lowercased().hasPrefix("bytes="), size > 0 else { return nil }
        let spec = header.dropFirst(6).split(separator: ",").first.map(String.init) ?? ""
        let parts = spec.split(separator: "-", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard parts.count == 2 else { return nil }
        if parts[0].isEmpty {
            guard let suffix = UInt64(parts[1]), suffix > 0 else { return nil }
            return (size - min(suffix, size), size - 1)
        }
        guard let start = UInt64(parts[0]), start < size else { return nil }
        let end = UInt64(parts[1]).map { min($0, size - 1) } ?? size - 1
        return end >= start ? (start, end) : nil
    }

    static func contentType(_ path: String) -> String {
        switch ShareListing.fileExtension(path) ?? "" {
        case "mkv": "video/x-matroska"
        case "mp4", "m4v": "video/mp4"
        case "mov": "video/quicktime"
        case "webm": "video/webm"
        case "avi": "video/x-msvideo"
        case "ts": "video/mp2t"
        case "vtt": "text/vtt"
        case "srt": "application/x-subrip"
        case "ass", "ssa": "text/x-ssa"
        default: "application/octet-stream"
        }
    }

    private static func send(_ connection: NWConnection, _ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            })
        }
    }
}

/// Runs a block at most once (a listener reports several states).
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func run(_ block: () -> Void) {
        let first = lock.withLock { () -> Bool in
            defer { done = true }
            return !done
        }
        if first {
            block()
        }
    }
}
