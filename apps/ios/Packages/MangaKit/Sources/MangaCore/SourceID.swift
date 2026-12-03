import CryptoKit
import Foundation

/// Source IDs, computed exactly as `HttpSource.generateId` does upstream.
///
/// The ID is the first 8 bytes of the MD5 of `"\(name.lowercased())/\(lang)/\(versionId)"`,
/// read big-endian, with the sign bit cleared. Android backups and the J2K database key
/// everything on this value, so it has to match bit for bit.
public enum SourceID {
    public static func generate(name: String, lang: String, versionId: Int = 1) -> Int64 {
        // Kotlin's `lowercase()` uses the root locale; Swift's `lowercased()` is
        // locale-independent too, so both give the same result for non-ASCII names.
        let key = "\(name.lowercased())/\(lang)/\(versionId)"
        let digest = Insecure.MD5.hash(data: Data(key.utf8))
        let high = digest.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return Int64(bitPattern: high & UInt64(Int64.max))
    }
}
