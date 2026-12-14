import CryptoKit
import Foundation
import os

/// Which novel source ids hold whole books (imported files, Project Gutenberg, OPDS servers) rather than web novels
/// from a plugin. The app registers its book servers at launch and when one is added; account sync reads this to
/// give a novel it creates from another device's row the right kind.
public enum NovelBookSources {
    private static let registered = OSAllocatedUnfairLock(initialState: Set<Int64>())

    /// `md5("novel/local")` and `md5("novel/gutenberg")` (`NovelIDs` in NovelCore computes the same).
    public static let localSourceID = sourceID(forKey: "novel/local")
    public static let gutenbergSourceID = sourceID(forKey: "novel/gutenberg")

    static func sourceID(forKey key: String) -> Int64 {
        let digest = Insecure.MD5.hash(data: Data(key.utf8))
        let high = digest.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return Int64(bitPattern: high & UInt64(Int64.max))
    }

    public static func register(_ ids: [Int64]) {
        registered.withLock { $0.formUnion(ids) }
    }

    public static func contains(_ sourceID: Int64) -> Bool {
        sourceID == localSourceID || sourceID == gutenbergSourceID || registered.withLock { $0.contains(sourceID) }
    }

    /// The kind of a novel an account-sync row creates: the row's own `novel_kind` when it names one, else a book for
    /// a `sha256:` url and for the source ids of imported books, Project Gutenberg and OPDS servers, else the kind
    /// other novels of that source already have, else a web novel.
    public static func inferredKind(
        declared: String?,
        sourceID: Int64,
        url: String,
        siblingKind: NovelKind? = nil
    ) -> NovelKind {
        if let declared, let kind = NovelKind(syncName: declared) {
            return kind
        }
        if url.hasPrefix("sha256:") || contains(sourceID) {
            return .book
        }
        return siblingKind ?? .web
    }
}

public extension NovelKind {
    /// The kind as account sync writes it (`novel_kind` of a library row): `web`, `light` or `book`.
    var syncName: String {
        switch self {
        case .web: "web"
        case .light: "light"
        case .book: "book"
        }
    }

    init?(syncName: String) {
        guard let kind = Self.allCases.first(where: { $0.syncName == syncName.lowercased() }) else { return nil }
        self = kind
    }
}
