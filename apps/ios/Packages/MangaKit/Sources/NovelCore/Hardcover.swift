import Foundation

/// Hardcover's GraphQL API (`https://api.hardcover.app/v1/graphql`) for books (tracker 7702), as desktop's
/// `yorin-track` crate and Android's `HardcoverNovelApi` do. The login is a personal API token the user pastes in
/// Settings › Tracking; the api writes what differs from Hardcover's own row (read before write): the status (it
/// starts or finishes a read there, so it is never sent twice), the rating, and the pages of the read in progress. The
/// shapes follow docs.hardcover.app (User Books, Searching, "Updating a Book's Progress") and its published schema.
///
/// Units: `remoteID` is the book id and `libraryID` the user's `user_books` id. The stored status is the shared one
/// (1 reading, 2 completed, 3 on hold, 4 dropped, 5 plan to read); `Hardcover.status(forStored:)` and
/// `Hardcover.storedStatus(forHardcover:)` map it onto Hardcover's `status_id`. The score is 0-10 here and 0-5 (halves)
/// there. Progress is chapters read; Hardcover keeps pages (`user_book_reads.progress_pages`), so with the chapter
/// total and the edition's page count the two convert through a fraction. A book with no page count or no chapter
/// total keeps status and rating only.
///
/// Rate limits (free plan: 60 a minute, burst 10, 5000 a day) count top-level fields, so every request has one.
public enum Hardcover {
    public static let api = "https://api.hardcover.app/v1/graphql"
    /// Where the user makes a token, with the scopes the app needs ticked (as desktop's login form).
    public static let tokenURL =
        "https://hardcover.app/account/api/keys/new?scope=read:me+read:library+write:library+read:catalog"
    public static let name = "Hardcover"
    public static let userAgent = "Yorin (https://yorin.app)"
    public static let perPage = 100
    public static let listCap = 1000

    /// Hardcover `status_id`s.
    public static let wantToRead = 1
    public static let currentlyReading = 2
    public static let read = 3
    public static let paused = 4
    public static let didNotFinish = 5
    public static let ignored = 6

    /// The stored status (reading 1, completed 2, on hold 3, dropped 4, plan to read 5) onto Hardcover's.
    public static func status(forStored stored: Int) -> Int {
        switch stored {
        case 5: wantToRead
        case 2: read
        case 3: paused
        case 4: didNotFinish
        default: currentlyReading
        }
    }

    /// Hardcover's status onto the stored one (Ignored counts as dropped).
    public static func storedStatus(forHardcover status: Int) -> Int {
        switch status {
        case wantToRead: 5
        case read: 2
        case paused: 3
        case didNotFinish, ignored: 4
        default: 1
        }
    }

    /// The token as pasted: Hardcover shows it with a `Bearer ` prefix; quotes and spaces get trimmed too.
    public static func cleanToken(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")).trimmingCharacters(in: .whitespaces)
        for prefix in ["Bearer ", "bearer "] where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func bookURL(slug: String?, id: Int64) -> String {
        guard let slug, !slug.isEmpty else { return "https://hardcover.app/id/book/\(id)" }
        return "https://hardcover.app/books/\(slug)"
    }

    /// Chapters for a page: the fraction of the book, over `total` chapters.
    public static func chapters(forPagesRead pagesRead: Int64, pages: Int64, total: Int) -> Int {
        guard pages > 0, total > 0 else { return 0 }
        return Int((Double(min(max(pagesRead, 0), pages)) / Double(pages) * Double(total)).rounded())
    }

    /// Pages for a chapter count: the same fraction the other way, never past the last page.
    public static func pages(forChapters chapters: Double, total: Int, pages: Int64) -> Int64 {
        guard pages > 0, total > 0 else { return 0 }
        let clamped = min(max(chapters, 0), Double(total))
        return Int64((clamped / Double(total) * Double(pages)).rounded())
    }

    /// The rating a 0-10 score makes: 0-5 in half steps, nil to clear it.
    public static func rating(forScore score: Double) -> Double? {
        let value = (min(max(score, 0), 10) * 10).rounded() / 20
        return value > 0 ? value : nil
    }

    // MARK: Documents

    private static let userBook = "id status_id rating updated_at book { id slug title pages image { url } } "
        + "edition { pages } user_book_reads(where: {finished_at: {_is_null: true}}, order_by: {id: desc}, limit: 1) "
        + "{ id started_at progress_pages }"

    static let me = "query { me { id username } }"
    static let search = "query ($q: String!) { search(query: $q, query_type: \"Book\", per_page: 20, page: 1) "
        + "{ results } }"
    static let find = "query ($book: Int!, $user: Int!) { user_books(where: {book_id: {_eq: $book}, "
        + "user_id: {_eq: $user}}, limit: 1) { \(userBook) } }"
    static let fetch = "query ($id: Int!) { user_books_by_pk(id: $id) { \(userBook) } }"
    static let insert = "mutation ($object: UserBookCreateInput!) { insert_user_book(object: $object) "
        + "{ error id user_book { \(userBook) } } }"
    static let update = "mutation ($id: Int!, $object: UserBookUpdateInput!) { update_user_book(id: $id, "
        + "object: $object) { error user_book { \(userBook) } } }"
    static let updateRead = "mutation ($id: Int!, $object: DatesReadInput!) { update_user_book_read(id: $id, "
        + "object: $object) { error user_book_read { id progress_pages } } }"
    static let delete = "mutation ($id: Int!) { delete_user_book(id: $id) { id } }"
    /// The user's shelves except Ignored, `perPage` a page.
    static let list = "query ($user: Int!, $limit: Int!, $offset: Int!) { user_books(where: "
        + "{user_id: {_eq: $user}, status_id: {_in: [1, 2, 3, 4, 5]}}, order_by: {id: asc}, limit: $limit, "
        + "offset: $offset) { \(userBook) } }"

    // MARK: Answers

    /// What a response tells: 401 and an `invalid-jwt` error are a bad or expired token; otherwise the `data` object,
    /// as JSON. Nothing about the token or the body is kept in a message.
    public static func judge(status: Int, body: Data) throws -> Data {
        switch status {
        case 401: throw HardcoverError.unauthorized
        case 403:
            throw HardcoverError.api(
                "\(name) refused this token. Make a new token with library access at hardcover.app/account/api."
            )
        case 429: throw HardcoverError.rateLimited
        case 500 ... 599: throw HardcoverError.network("\(name): HTTP \(status)")
        case 200 ... 299: break
        default: throw HardcoverError.api("\(name) refused the request (HTTP \(status)).")
        }
        guard let root = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            throw HardcoverError.api("\(name) sent something unexpected.")
        }
        if let first = (root["errors"] as? [Any])?.first as? [String: Any] {
            let code = (first["extensions"] as? [String: Any])?["code"] as? String
            let message = first["message"] as? String ?? "Hardcover returned an error."
            if code == "invalid-jwt" || message.contains("JWT") {
                throw HardcoverError.unauthorized
            }
            throw HardcoverError.api("\(name): \(message)")
        }
        let data = root["data"] as? [String: Any] ?? [:]
        return (try? JSONSerialization.data(withJSONObject: data)) ?? Data("{}".utf8)
    }
}

public enum HardcoverError: Error, Equatable, LocalizedError {
    /// A bad or expired token.
    case unauthorized
    case rateLimited
    case network(String)
    case api(String)

    public var errorDescription: String? {
        switch self {
        case .unauthorized: "Hardcover didn't accept that token. Make a new one in Settings, Tracking."
        case .rateLimited: "Hardcover is busy (too many requests). Try again in a minute."
        case let .network(message), let .api(message): message
        }
    }
}

/// What the api needs of the login.
public protocol HardcoverSession: Sendable {
    var token: String? { get }
    var userID: Int64? { get }
    func save(token: String, userID: Int64, username: String)
}

/// Sends one GraphQL document with the token (variables as JSON text) and answers its `data` as JSON.
public typealias HardcoverTransport = @Sendable (_ token: String, _ query: String, _ variables: String) async throws
    -> Data

/// The user's `user_books` row for a book as an entry.
public struct HardcoverEntry: Equatable, Sendable {
    public var remoteID: Int64
    public var libraryID: Int64
    public var title: String
    /// The stored status (1 reading, 2 completed, 3 on hold, 4 dropped, 5 plan to read).
    public var status: Int
    public var progress: Int
    public var total: Int
    /// 0-10.
    public var score: Double
    public var startDate: Int64
    public var updatedAt: Int64
    public var url: String
    public var cover: String?
}

/// A book of Hardcover's search.
public struct HardcoverHit: Equatable, Sendable {
    public var remoteID: Int64
    public var title: String
    public var cover: String?
    public var summary: String?
    public var year: Int?
    public var url: String
}

/// A novel track as the api sees it.
public struct HardcoverTrack: Equatable, Sendable {
    public var remoteID: Int64
    public var libraryID: Int64?
    public var status: Int
    public var progress: Double
    public var total: Int
    public var score: Double

    public init(remoteID: Int64, libraryID: Int64?, status: Int, progress: Double, total: Int, score: Double) {
        self.remoteID = remoteID
        self.libraryID = libraryID
        self.status = status
        self.progress = progress
        self.total = total
        self.score = score
    }
}

public struct HardcoverAPI: Sendable {
    let session: any HardcoverSession
    let transport: HardcoverTransport

    public init(session: any HardcoverSession, transport: @escaping HardcoverTransport) {
        self.session = session
        self.transport = transport
    }

    public var isLoggedIn: Bool {
        session.token != nil
    }

    private static func encode(_ variables: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: variables, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(bytes: data, encoding: .utf8) ?? "{}"
    }

    private static func object(_ data: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    private func run(_ query: String, _ variables: [String: Any] = [:]) async throws -> [String: Any] {
        guard let token = session.token else { throw HardcoverError.unauthorized }
        return try await Self.object(transport(token, query, Self.encode(variables)))
    }

    private func userID() throws -> Int64 {
        guard let id = session.userID else { throw HardcoverError.unauthorized }
        return id
    }

    /// Checks a pasted token with `me` and keeps the user's id and name.
    public func login(_ raw: String) async throws {
        let token = Hardcover.cleanToken(raw)
        guard !token.isEmpty else { throw HardcoverError.api("Paste your Hardcover API token.") }
        let data: [String: Any]
        do {
            data = try await Self.object(transport(token, Hardcover.me, "{}"))
        } catch HardcoverError.unauthorized {
            throw HardcoverError.api(
                "Hardcover didn't accept that token. Check that you copied all of it, and that it hasn't expired."
            )
        }
        // `me` is a list on the schema; older docs show one object.
        let me = (data["me"] as? [Any])?.first as? [String: Any] ?? data["me"] as? [String: Any]
        guard let id = me.flatMap({ HardcoverRows.int($0["id"]) }), id > 0 else {
            throw HardcoverError.api("Hardcover didn't say who this token belongs to. Does it have the read:me scope?")
        }
        session.save(token: token, userID: id, username: me?["username"] as? String ?? "")
    }

    // MARK: Search

    public func search(_ query: String) async throws -> [HardcoverHit] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        let data = try await run(Hardcover.search, ["q": text])
        return try Self.parseSearch(data)
    }

    static func parseSearch(_ data: [String: Any]) throws -> [HardcoverHit] {
        let search = data["search"] as? [String: Any]
        if let error = search?["error"] as? String, !error.isEmpty {
            throw HardcoverError.api("\(Hardcover.name): \(error)")
        }
        var results = search?["results"]
        if let text = results as? String {
            results = (try? JSONSerialization.jsonObject(with: Data(text.utf8)))
        }
        let hits = (results as? [String: Any])?["hits"] as? [Any] ?? []
        return hits.compactMap { (($0 as? [String: Any])?["document"] as? [String: Any]).flatMap(hit) }
    }

    /// A Typesense search document (`results.hits[].document`) as a card.
    static func hit(_ doc: [String: Any]) -> HardcoverHit? {
        guard let id = HardcoverRows.int(doc["id"]), id > 0, let title = doc["title"] as? String,
              !title.isEmpty else { return nil }
        return HardcoverHit(
            remoteID: id,
            title: title,
            cover: HardcoverRows.cover(doc["image"]),
            summary: (doc["description"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            year: HardcoverRows.int(doc["release_year"]).map(Int.init),
            url: Hardcover.bookURL(slug: doc["slug"] as? String, id: id)
        )
    }

    // MARK: Rows

    private func find(book: Int64) async throws -> [String: Any]? {
        let data = try await run(Hardcover.find, ["book": book, "user": userID()])
        return (data["user_books"] as? [Any])?.first as? [String: Any]
    }

    private func fetch(libraryID: Int64) async throws -> [String: Any]? {
        try await run(Hardcover.fetch, ["id": libraryID])["user_books_by_pk"] as? [String: Any]
    }

    private func row(of track: HardcoverTrack) async throws -> [String: Any]? {
        if let id = track.libraryID, id > 0, let row = try await fetch(libraryID: id) {
            return row
        }
        return try await find(book: track.remoteID)
    }

    /// The user's entry for a book, nil when it is not on their shelves. `total` is the novel's chapter count.
    public func entry(remoteID: Int64, total: Int) async throws -> HardcoverEntry? {
        try await find(book: remoteID).flatMap { HardcoverRows.entry($0, total: total) }
    }

    /// Adds the book as Want to read and answers the new row's id.
    private func add(book: Int64) async throws -> Int64 {
        let data = try await run(
            Hardcover.insert, ["object": ["book_id": book, "status_id": Hardcover.wantToRead] as [String: Any]]
        )
        let result = data["insert_user_book"] as? [String: Any]
        try Self.checkMutation(result)
        guard let id = HardcoverRows.int(result?["id"])
        else { throw HardcoverError.api("Hardcover didn't add the book.") }
        return id
    }

    private static func checkMutation(_ result: Any?) throws {
        if let error = (result as? [String: Any])?["error"] as? String, !error.isEmpty {
            throw HardcoverError.api("\(Hardcover.name): \(error)")
        }
    }

    /// Writes what differs from Hardcover's own row; answers the row's id and when it was written.
    public func save(_ track: HardcoverTrack) async throws -> (libraryID: Int64, updatedAt: Int64) {
        var row = try await row(of: track)
        if row == nil {
            // Not on the user's shelves (or removed on the site): add it, then send the rest.
            let id = try await add(book: track.remoteID)
            row = try await fetch(libraryID: id)
            guard row != nil else { throw HardcoverError.api("Hardcover didn't add the book.") }
        }
        guard let row,
              let id = HardcoverRows.int(row["id"])
        else { throw HardcoverError.api("Hardcover sent something unexpected.") }
        let wantStatus = Hardcover.status(forStored: track.status)
        var changes: [String: Any] = [:]
        if HardcoverRows.int(row["status_id"]).map(Int.init) != wantStatus {
            changes["status_id"] = wantStatus
        }
        let wantRating = Hardcover.rating(forScore: track.score)
        let haveRating = (row["rating"] as? NSNumber)?.doubleValue ?? 0
        if abs((wantRating ?? 0) - haveRating) > 0.01 {
            changes["rating"] = wantRating.map { $0 as Any } ?? NSNull()
        }
        var read = HardcoverRows.currentRead(row)
        if !changes.isEmpty {
            let data = try await run(Hardcover.update, ["id": id, "object": changes])
            let result = data["update_user_book"] as? [String: Any]
            try Self.checkMutation(result)
            // The server may have started a read by now.
            read = (result?["user_book"] as? [String: Any]).flatMap(HardcoverRows.currentRead) ?? read
        }
        if wantStatus == Hardcover.currentlyReading, track.total > 0, track.progress > 0 {
            let target = Hardcover.pages(
                forChapters: track.progress, total: track.total, pages: HardcoverRows.pages(row)
            )
            let have = read.flatMap { HardcoverRows.int($0["progress_pages"]) }
            if let read, let readID = HardcoverRows.int(read["id"]), target > 0, have != target {
                let data = try await run(
                    Hardcover.updateRead, ["id": readID, "object": ["progress_pages": target] as [String: Any]]
                )
                try Self.checkMutation(data["update_user_book_read"])
            }
        }
        return (id, Int64(Date().timeIntervalSince1970 * 1000))
    }

    /// Takes the book off the user's shelves; a book already gone is fine.
    public func delete(_ track: HardcoverTrack) async throws {
        guard let id = track.libraryID, id > 0 else { return }
        _ = try await run(Hardcover.delete, ["id": id])
    }

    /// The user's shelves except Ignored, `Hardcover.perPage` a page, up to `Hardcover.listCap`. Chapter totals are
    /// unknown here: progress reads 0 until the book is linked to a novel.
    public func list() async throws -> [HardcoverEntry] {
        let user = try userID()
        var out: [HardcoverEntry] = []
        for page in 0 ..< Hardcover.listCap / Hardcover.perPage {
            let data = try await run(
                Hardcover.list, ["user": user, "limit": Hardcover.perPage, "offset": page * Hardcover.perPage]
            )
            let rows = (data["user_books"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
            out += rows.compactMap { HardcoverRows.entry($0, total: 0) }
            if rows.count < Hardcover.perPage {
                break
            }
        }
        return out
    }
}

/// Reading the answers.
enum HardcoverRows {
    static func int(_ value: Any?) -> Int64? {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            return number.int64Value
        }
        if let text = value as? String {
            return Int64(text.trimmingCharacters(in: .whitespaces))
        }
        return nil
    }

    static func cover(_ image: Any?) -> String? {
        let url = (image as? [String: Any])?["url"] as? String ?? image as? String
        return url.flatMap { $0.hasPrefix("http") ? $0 : nil }
    }

    static func currentRead(_ row: [String: Any]) -> [String: Any]? {
        (row["user_book_reads"] as? [Any])?.first as? [String: Any]
    }

    /// The pages of the edition the user reads, else the book's.
    static func pages(_ row: [String: Any]) -> Int64 {
        if let pages = int((row["edition"] as? [String: Any])?["pages"]), pages > 0 {
            return pages
        }
        if let pages = int((row["book"] as? [String: Any])?["pages"]), pages > 0 {
            return pages
        }
        return 0
    }

    private static func dateMillis(_ date: String?) -> Int64 {
        guard let day = date.map({ String($0.prefix(10)) }) else { return 0 }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: day).map { Int64($0.timeIntervalSince1970 * 1000) } ?? 0
    }

    private static func instantMillis(_ value: String?) -> Int64 {
        // "2026-11-02T10:20:30.000000+00:00": the fraction goes (the formatter takes three digits at most).
        guard let value = value?.replacingOccurrences(of: "\\.\\d+", with: "", options: .regularExpression)
        else { return 0 }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value).map { Int64($0.timeIntervalSince1970 * 1000) } ?? 0
    }

    /// A `user_books` row as the user's entry; `total` is the novel's chapter count (0 when unknown).
    static func entry(_ row: [String: Any], total: Int) -> HardcoverEntry? {
        guard let libraryID = int(row["id"]), let hc = int(row["status_id"]).map(Int.init),
              let book = row["book"] as? [String: Any], let remoteID = int(book["id"]) else { return nil }
        let read = currentRead(row)
        let progress: Int = if hc == Hardcover.read, total > 0 {
            total
        } else if hc == Hardcover.wantToRead {
            0
        } else {
            read.flatMap { int($0["progress_pages"]) }
                .map { Hardcover.chapters(forPagesRead: $0, pages: pages(row), total: total) } ?? 0
        }
        return HardcoverEntry(
            remoteID: remoteID,
            libraryID: libraryID,
            title: book["title"] as? String ?? "",
            status: Hardcover.storedStatus(forHardcover: hc),
            progress: progress,
            total: total,
            score: ((row["rating"] as? NSNumber)?.doubleValue ?? 0) * 2,
            startDate: dateMillis(read?["started_at"] as? String),
            updatedAt: instantMillis(row["updated_at"] as? String),
            url: Hardcover.bookURL(slug: book["slug"] as? String, id: remoteID),
            cover: cover(book["image"])
        )
    }
}
