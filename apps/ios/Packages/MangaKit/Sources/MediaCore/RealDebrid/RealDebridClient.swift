import Foundation

/// A Real-Debrid client for one API key over `MediaHTTP` (https://api.real-debrid.com/), remembering the torrents
/// it found or added this session (hash → torrent), so the next episode of a season pack needs only `info`.
///
/// The key travels in the `Authorization` header on every call and nowhere else. Transport errors become `.network`
/// (their text could hold the URL), and the description never prints the key.
///
/// An explicit enqueue adds a hash, inspects its files, and selects only the requested video; playback later polls
/// until downloaded and unrestricts its host link. A torrent Real-Debrid refuses or that dies during playback is
/// deleted and added once more.
public actor RealDebridClient: CustomStringConvertible {
    private let http: any MediaHTTP
    private let key: String
    private var known: [String: RealDebridTorrent] = [:]
    /// A cached torrent goes `downloaded` fast, but not synchronously: a few polls after selecting its file.
    static let downloadRetries = 4
    static let downloadWait: Duration = .milliseconds(1500)
    /// RD's account torrent list accepts up to 5000 entries per page.
    static let torrentListPageSize = 5000
    /// Avoid downloading the account list again every time the user opens the stream picker.
    static let torrentListCacheSeconds: TimeInterval = 20
    private var accountDownloadedHashes: Set<String>?
    private var accountHashesFetchedAt: Date?

    public init(http: any MediaHTTP, key: String) {
        self.http = http
        self.key = key.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public nonisolated var description: String {
        "RealDebridClient"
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
            throw RealDebridError.network
        }
        if let error = RealDebridAPI.error(status: response.status, body: response.body) {
            throw error
        }
        return response.body
    }

    /// `GET /user`: validates the key; the plan for Settings.
    public func account() async throws -> RealDebridAccount {
        try await RealDebridAPI.account(send(.get, RealDebridAPI.userURL, headers: auth))
    }

    /// Finds which requested hashes are already downloaded in this Real-Debrid account. RD disabled its global
    /// instant-availability endpoint, so this deliberately does not claim knowledge of the wider RD cache.
    public func cached(_ hashes: [String]) async throws -> Set<String> {
        let asked = Set(hashes.compactMap(RealDebridAPI.normalizeHash))
        guard !asked.isEmpty else { return [] }

        // Keep tracking torrents this client explicitly added. The account list can be empty/no-content on a
        // successful response; querying known IDs lets the picker detect completion without adding the magnet again.
        let knownHashes = asked.intersection(known.keys)
        var downloadedKnown: Set<String> = []
        for hash in knownHashes {
            guard let prior = known[hash] else { continue }
            let current = try await torrent(prior.id, expectedHash: hash)
            known[hash] = current
            if current.isDownloaded { downloadedKnown.insert(hash) }
        }

        let untracked = asked.subtracting(knownHashes)
        guard !untracked.isEmpty else { return downloadedKnown }
        do {
            return downloadedKnown.union(untracked.intersection(try await downloadedHashesInAccount()))
        } catch {
            // Don't lose a positive info result just because the account-list endpoint failed for other hashes.
            if !downloadedKnown.isEmpty { return downloadedKnown }
            throw error
        }
    }

    private func downloadedHashesInAccount() async throws -> Set<String> {
        if let accountDownloadedHashes, let accountHashesFetchedAt,
           Date().timeIntervalSince(accountHashesFetchedAt) < Self.torrentListCacheSeconds {
            return accountDownloadedHashes
        }
        var out: Set<String> = []
        var offset = 0
        while true {
            let body = try await send(
                .get,
                RealDebridAPI.torrentsURL(offset: offset, limit: Self.torrentListPageSize),
                headers: auth
            )
            let count = try RealDebridAPI.torrentListCount(body)
            out.formUnion(try RealDebridAPI.downloadedTorrentHashes(body))
            guard count == Self.torrentListPageSize else { break }
            offset += count
        }
        accountDownloadedHashes = out
        accountHashesFetchedAt = Date()
        return out
    }

    /// Adds a selected add-on torrent to the user's RD account and selects the matching video file so RD can cache
    /// it. There is no global availability probe anymore: adding is the explicit user action. A ready hash already
    /// listed in the account is not re-added.
    public func enqueue(
        hash raw: String,
        fileIdx: Int?,
        filename: String?,
        episode: (season: Int, number: Int)?
    ) async throws -> Bool {
        guard let hash = RealDebridAPI.normalizeHash(raw) else { throw RealDebridError.invalidHash }
        if let existing = known[hash] {
            let current = try await torrent(existing.id, expectedHash: hash)
            known[hash] = current
            if !current.isDead {
                // Already added in this app session (queued, downloading, or downloaded): don't submit a duplicate.
                return false
            }
            known[hash] = nil
            try? await delete(existing.id)
        }

        let current: Set<String>
        do {
            current = try await downloadedHashesInAccount()
        } catch RealDebridError.badAnswer {
            throw RealDebridError.api("The /torrents account-list response format was unrecognized.")
        }
        if current.contains(hash) {
            return false
        }
        let id: String
        do {
            id = try await addMagnet(hash: hash)
        } catch RealDebridError.badAnswer {
            throw RealDebridError.api("The /torrents/addMagnet response was unrecognized.")
        }
        let item: RealDebridTorrent
        do {
            item = try await torrent(id, expectedHash: hash)
        } catch RealDebridError.badAnswer {
            throw RealDebridError.api("The /torrents/info response was incomplete or unrecognized.")
        }
        guard let file = TorBoxFilePicker.pick(item.files, fileIdx: fileIdx, filename: filename, episode: episode)
        else { throw RealDebridError.noVideo }
        try await selectFiles(id, fileIDs: [file])
        known[hash] = item
        accountDownloadedHashes = nil
        accountHashesFetchedAt = nil
        return true
    }

    public func torrent(_ id: String, expectedHash: String? = nil) async throws -> RealDebridTorrent {
        try await RealDebridAPI.torrentInfo(
            send(.get, RealDebridAPI.infoURL(id), headers: auth),
            fallbackID: id,
            fallbackHash: expectedHash
        )
    }

    /// Adds a magnet for a hash; Real-Debrid answers the existing torrent's id when it is already in the account.
    public func addMagnet(hash: String) async throws -> String {
        var headers = auth
        headers["Content-Type"] = "application/x-www-form-urlencoded"
        let body = try await send(
            .post,
            RealDebridAPI.addMagnetURL,
            headers: headers,
            body: RealDebridAPI.addMagnetBody(hash: hash)
        )
        return try RealDebridAPI.addedID(body)
    }

    public func selectFiles(_ id: String, fileIDs: [Int64]) async throws {
        var headers = auth
        headers["Content-Type"] = "application/x-www-form-urlencoded"
        do {
            _ = try await send(
                .post,
                RealDebridAPI.selectFilesURL(id),
                headers: headers,
                body: RealDebridAPI.selectFilesBody(fileIDs: fileIDs)
            )
        } catch let error as RealDebridError {
            // RD returns HTTP 202 / error_code 31 when these files have
            // already been selected. That's an idempotent success, not a
            // playback failure: continue to poll the torrent and unrestrict
            // its existing host link.
            guard case let .api(message) = error,
                  message == "action_already_done" else { throw error }
        }
    }

    /// Removes a torrent from the account (a dead one, before adding it again).
    public func delete(_ id: String) async throws {
        _ = try await send(.delete, RealDebridAPI.deleteURL(id), headers: auth)
    }

    /// The HTTPS link of one Real-Debrid host link.
    public func unrestrict(link: String) async throws -> String {
        var headers = auth
        headers["Content-Type"] = "application/x-www-form-urlencoded"
        return try await RealDebridAPI.downloadURL(send(
            .post,
            RealDebridAPI.unrestrictURL,
            headers: headers,
            body: RealDebridAPI.unrestrictBody(link: link)
        ))
    }

    /// The torrent with `hash` in the account: remembered, else added. Its files are listed.
    public func ensure(hash raw: String) async throws -> RealDebridTorrent {
        guard let hash = RealDebridAPI.normalizeHash(raw) else { throw RealDebridError.invalidHash }
        if let torrent = known[hash] {
            return torrent
        }
        let id = try await addMagnet(hash: hash)
        let torrent = try await torrent(id, expectedHash: hash)
        known[hash] = torrent
        return torrent
    }

    /// Waits until a torrent is `downloaded` (a cached one, after its file is selected); throws `.notCached` when
    /// it will never finish, `.noVideo` when it has no host link.
    private func waitDownloaded(_ id: String, expectedHash: String) async throws -> RealDebridTorrent {
        var tries = 0
        while true {
            let torrent = try await torrent(id, expectedHash: expectedHash)
            if torrent.isDownloaded {
                return torrent
            }
            if torrent.isDead {
                throw RealDebridError.notCached
            }
            tries += 1
            guard tries <= Self.downloadRetries else { throw RealDebridError.notCached }
            try await Task.sleep(for: Self.downloadWait)
        }
    }

    /// The HTTPS link to play for a cached torrent stream: the torrent in the account, the right file, its link.
    public func link(
        hash: String,
        fileIdx: Int?,
        filename: String?,
        episode: (season: Int, number: Int)?
    ) async throws -> String {
        do {
            return try await linkOnce(hash: hash, fileIdx: fileIdx, filename: filename, episode: episode)
        } catch RealDebridError.notCached {
            // A remembered torrent died since: delete it and add it again once.
            if let old = known[RealDebridAPI.normalizeHash(hash) ?? ""] {
                known[old.hash] = nil
                try? await delete(old.id)
                return try await linkOnce(hash: hash, fileIdx: fileIdx, filename: filename, episode: episode)
            }
            throw RealDebridError.notCached
        }
    }

    private func linkOnce(
        hash: String,
        fileIdx: Int?,
        filename: String?,
        episode: (season: Int, number: Int)?
    ) async throws -> String {
        let torrent = try await ensure(hash: hash)
        // The shared file picker works on the torrent's files (already `TorBoxFile`s, same rules as TorBox).
        guard let file = TorBoxFilePicker.pick(torrent.files, fileIdx: fileIdx, filename: filename, episode: episode)
        else { throw RealDebridError.noVideo }
        try await selectFiles(torrent.id, fileIDs: [file])
        let done = try await waitDownloaded(torrent.id, expectedHash: hash)
        known[torrent.hash] = done
        guard let hostLink = done.links.first else { throw RealDebridError.noVideo }
        return try await unrestrict(link: hostLink)
    }
}

private extension [String] {
    func chunked(into size: Int) -> [[String]] {
        guard size > 0 else { return [self] }
        return stride(from: 0, to: count, by: size).map { Array(self[$0 ..< Swift.min($0 + size, count)]) }
    }
}
