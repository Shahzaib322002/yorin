import Foundation

/// A TorBox client for one API key over `MediaHTTP` (`docs/TORBOX.md`), remembering the torrents it found or added
/// this session (hash → torrent), so the next episode of a season pack needs only `requestdl`.
///
/// The key travels in the `Authorization` header, except for `requestdl`, which TorBox only accepts as `token=` in
/// the query; that URL is built, sent and dropped. Transport errors become `.network` (their text could hold the
/// URL), and the description never prints the key.
public actor TorBoxClient: CustomStringConvertible {
    private let http: any MediaHTTP
    private let key: String
    private var known: [String: TorBoxTorrent] = [:]
    /// A torrent just added may need a moment before TorBox lists its files.
    static let filesRetries = 3
    static let filesWait: Duration = .milliseconds(1500)

    public init(http: any MediaHTTP, key: String) {
        self.http = http
        self.key = key.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public nonisolated var description: String {
        "TorBoxClient"
    }

    private var auth: [String: String] {
        ["Authorization": "Bearer \(key)", "Accept": "application/json"]
    }

    private func send(
        _ method: MediaHTTPMethod,
        _ url: String,
        headers: [String: String],
        body: Data? = nil
    ) async throws -> Data {
        let response: MediaHTTPResponse
        do {
            response = try await http.send(method, url, headers: headers, body: body)
        } catch {
            throw TorBoxError.network
        }
        if let error = TorBoxAPI.error(status: response.status, body: response.body) {
            throw error
        }
        return response.body
    }

    /// `GET /user/me`: validates the key; the plan for Settings.
    public func account() async throws -> TorBoxAccount {
        try await TorBoxAPI.account(send(.get, TorBoxAPI.userURL, headers: auth))
    }

    /// The hashes among `hashes` TorBox has cached (normalised), in one call; none asked when none is valid.
    public func cached(_ hashes: [String]) async throws -> Set<String> {
        let asked = TorBoxAPI.checkCachedHashes(hashes)
        guard !asked.isEmpty else { return [] }
        var headers = auth
        headers["Content-Type"] = "application/json"
        let body = try await send(
            .post,
            TorBoxAPI.checkCachedURL,
            headers: headers,
            body: TorBoxAPI.checkCachedBody(asked)
        )
        return try TorBoxAPI.cachedHashes(body)
    }

    public func myList(bypassCache: Bool = false) async throws -> [TorBoxTorrent] {
        try await TorBoxAPI.torrents(send(.get, TorBoxAPI.myListURL(bypassCache: bypassCache), headers: auth))
    }

    public func torrent(_ id: Int64) async throws -> TorBoxTorrent? {
        try await TorBoxAPI.torrents(send(.get, TorBoxAPI.torrentURL(id), headers: auth)).first
    }

    /// Adds a torrent to the account. The default only accepts cached torrents; queueing explicitly opts into
    /// uncached downloads, which count toward TorBox's uncached-add limit.
    public func create(hash: String, addOnlyIfCached: Bool = true) async throws -> Int64 {
        let body = try await createResponse(hash: hash, addOnlyIfCached: addOnlyIfCached)
        return try TorBoxAPI.createdID(body, hash: hash)
    }

    private func createResponse(
        hash: String,
        addOnlyIfCached: Bool,
        name: String? = nil,
        trackers: [String] = []
    ) async throws -> Data {
        var headers = auth
        headers["Content-Type"] = "multipart/form-data; boundary=\(TorBoxAPI.boundary)"
        return try await send(
            .post,
            TorBoxAPI.createURL,
            headers: headers,
            body: TorBoxAPI.multipart(TorBoxAPI.createForm(
                hash: hash,
                addOnlyIfCached: addOnlyIfCached,
                name: name,
                trackers: trackers
            ))
        )
    }

    /// Sends an uncached torrent to the account when the user explicitly picks its TorBox row. A fresh list check
    /// avoids duplicates. Tracker URLs and the add-on's release name help TorBox resolve the queued magnet metadata.
    public func enqueue(hash raw: String, name: String? = nil, trackers: [String] = []) async throws -> Bool {
        guard let hash = TorBoxAPI.normalizeHash(raw) else { throw TorBoxError.invalidHash }
        let list = try await myList(bypassCache: true)
        if TorBoxAPI.find(list, hash: hash) != nil {
            return false
        }
        do {
            // A queued success may not have a torrent id until TorBox promotes it to an active download.
            _ = try await createResponse(hash: hash, addOnlyIfCached: false, name: name, trackers: trackers)
            return true
        } catch TorBoxError.http(status: 409) {
            // Another device may have added the same hash between the list check and create.
            return false
        }
    }

    /// The CDN link of one file.
    public func requestDownload(torrentID: Int64, fileID: Int64) async throws -> String {
        let url = TorBoxAPI.requestDownloadURL(key: key, torrentID: torrentID, fileID: fileID)
        return try await TorBoxAPI.downloadURL(send(.get, url, headers: ["Accept": "application/json"]))
    }

    /// The torrent with `hash` in the account: remembered, else found in `mylist`, else added (only when cached),
    /// with its files.
    public func ensure(hash raw: String) async throws -> TorBoxTorrent {
        guard let hash = TorBoxAPI.normalizeHash(raw) else { throw TorBoxError.invalidHash }
        if let torrent = known[hash] {
            return torrent
        }
        let found = try await TorBoxAPI.find(myList(), hash: hash)
        var torrent: TorBoxTorrent
        if let found, !found.files.isEmpty {
            torrent = found
        } else {
            let id: Int64 = if let found {
                found.id
            } else {
                try await create(hash: hash)
            }
            var tries = 0
            while true {
                if let listed = try await self.torrent(id), !listed.files.isEmpty {
                    torrent = listed
                    break
                }
                tries += 1
                guard tries < Self.filesRetries else { throw TorBoxError.noVideo }
                try await Task.sleep(for: Self.filesWait)
            }
        }
        known[hash] = torrent
        return torrent
    }

    /// The HTTPS link to play for a cached torrent stream: the torrent in the account, the right file, its link.
    public func link(
        hash: String,
        fileIdx: Int?,
        filename: String?,
        episode: (season: Int, number: Int)?
    ) async throws -> String {
        let torrent = try await ensure(hash: hash)
        guard let file = TorBoxFilePicker.pick(torrent.files, fileIdx: fileIdx, filename: filename, episode: episode)
        else { throw TorBoxError.noVideo }
        do {
            return try await requestDownload(torrentID: torrent.id, fileID: file)
        } catch TorBoxError.http(status: 404) {
            // Removed from the account since: forget it and add it again once.
            known[torrent.hash] = nil
            let again = try await ensure(hash: hash)
            guard let file = TorBoxFilePicker.pick(again.files, fileIdx: fileIdx, filename: filename, episode: episode)
            else { throw TorBoxError.noVideo }
            return try await requestDownload(torrentID: again.id, fileID: file)
        }
    }
}
