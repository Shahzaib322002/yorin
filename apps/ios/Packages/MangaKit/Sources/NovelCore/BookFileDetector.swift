import Foundation
import SourceRuntime

/// Why a finished download is not a book (docs/NOVELS_PLAN.md, "Formats").
public enum BookFileRejection: String, Error, Sendable, Hashable {
    case html
    case archive
    case unknown
}

/// What a downloaded book file is, by its content (docs/NOVELS_PLAN.md, "Formats", detection steps 1-10). The
/// plugin's `format` is only a hint and never counts. Reference: `shared/novel-runtime/harness/detect.mjs`.
public enum BookFileDetector {
    public enum Format: String, Sendable, Hashable, CaseIterable {
        case epub, pdf, mobi, azw, djvu, rtf, cbr, cbz, docx
        case fb2Zip = "fb2.zip"
        case fb2, txt

        /// Yorin's own readers open it; every other format goes to another app.
        public var readsInApp: Bool {
            self == .epub || self == .pdf
        }

        /// The extension a stored file gets.
        public var fileExtension: String {
            rawValue
        }

        /// A plugin hint (`azw3` is the same container as `mobi`).
        public init?(hint: String?) {
            let value = hint?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            if value == "azw3" {
                self = .mobi
            } else if let format = Format(rawValue: value) {
                self = format
            } else {
                return nil
            }
        }
    }

    static let headLength = 65536
    static let pdfWindow = 1024
    static let textWindow = 4096
    static let imageExtensions = [".jpg", ".jpeg", ".png", ".webp", ".gif", ".avif"]

    /// The format of the file at `url`, or why it is not a book. A file that cannot be read is `unknown`.
    public static func detect(fileAt url: URL) -> Result<Format, BookFileRejection> {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .failure(.unknown) }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: headLength)) ?? Data()
        return detect(head: head) {
            guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
            return try? ZipArchive(data: data)
        }
    }

    /// The format of in-memory `data` (tests and small payloads).
    public static func detect(_ data: Data) -> Result<Format, BookFileRejection> {
        detect(head: data.prefix(headLength)) { try? ZipArchive(data: data) }
    }

    private static func detect(head: Data, zip: () -> ZipArchive?) -> Result<Format, BookFileRejection> {
        let bytes = [UInt8](head)
        if isHTML(bytes) {
            return .failure(.html)
        }
        if contains(Array("%PDF-".utf8), in: bytes, limit: pdfWindow) {
            return .success(.pdf)
        }
        if starts(Array("BOOKMOBI".utf8), in: bytes, at: 60) {
            return .success(.mobi)
        }
        if starts(Array("TPZ0".utf8), in: bytes, at: 0) || starts(Array("TPZ3".utf8), in: bytes, at: 0) {
            return .success(.azw)
        }
        if starts(Array("AT&TFORM".utf8), in: bytes, at: 0) {
            return .success(.djvu)
        }
        if starts(Array("{\\rtf".utf8), in: bytes, at: 0) {
            return .success(.rtf)
        }
        if starts([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07], in: bytes, at: 0) {
            return .success(.cbr)
        }
        if starts([0x50, 0x4B, 0x03, 0x04], in: bytes, at: 0) {
            return detectZip(zip())
        }
        if contains(Array("<FictionBook".utf8), in: bytes, limit: textWindow) {
            return .success(.fb2)
        }
        return isText(bytes) ? .success(.txt) : .failure(.unknown)
    }

    private static func detectZip(_ archive: ZipArchive?) -> Result<Format, BookFileRejection> {
        guard let archive else { return .failure(.archive) }
        if let mimetype = try? archive.contents(of: "mimetype", limit: 256),
           trimmed(mimetype) == Array("application/epub+zip".utf8) {
            return .success(.epub)
        }
        let names = Array(archive.entries.keys)
        if names.contains(where: { $0.lowercased().hasSuffix(".fb2") }) {
            return .success(.fb2Zip)
        }
        if names.contains("word/document.xml") {
            return .success(.docx)
        }
        let files = names.filter { !$0.hasSuffix("/") }
        let images = files.filter { name in
            let lower = name.lowercased()
            return imageExtensions.contains { lower.hasSuffix($0) }
        }
        if !files.isEmpty, images.count * 2 >= files.count {
            return .success(.cbz)
        }
        return .failure(.archive)
    }

    private static func isHTML(_ bytes: [UInt8]) -> Bool {
        var index = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D, 0x0C].contains(bytes[index]) {
            index += 1
        }
        let lower = bytes[index...].prefix(16).map { $0 >= 0x41 && $0 <= 0x5A ? $0 + 32 : $0 }
        return ["<!doctype html", "<html", "<head", "<body"].contains { lower.starts(with: Array($0.utf8)) }
    }

    private static func isText(_ bytes: [UInt8]) -> Bool {
        let head = Array(bytes.prefix(textWindow))
        guard !head.isEmpty, !head.contains(0) else { return false }
        if String(bytes: head, encoding: .utf8) != nil {
            return true
        }
        // A character cut by the window still counts: an unfinished multi-byte sequence at the very end.
        for cut in 1 ... 3 where head.count > cut {
            if isIncompleteTail(head, cut: cut), String(bytes: head.dropLast(cut), encoding: .utf8) != nil {
                return true
            }
        }
        return false
    }

    /// Whether the last `cut` bytes are the start of one multi-byte character that the window cut short.
    private static func isIncompleteTail(_ head: [UInt8], cut: Int) -> Bool {
        let lead = head[head.count - cut]
        let needed = lead >= 0xF0 ? 4 : lead >= 0xE0 ? 3 : lead >= 0xC0 ? 2 : 0
        return needed > cut && head.suffix(cut).dropFirst().allSatisfy { $0 & 0xC0 == 0x80 }
    }

    private static func starts(_ signature: [UInt8], in bytes: [UInt8], at offset: Int) -> Bool {
        bytes.count >= offset + signature.count && Array(bytes[offset ..< offset + signature.count]) == signature
    }

    private static func contains(_ signature: [UInt8], in bytes: [UInt8], limit: Int) -> Bool {
        let window = Array(bytes.prefix(limit))
        guard window.count >= signature.count else { return false }
        for start in 0 ... (window.count - signature.count) where window[start] == signature[0] {
            if Array(window[start ..< start + signature.count]) == signature {
                return true
            }
        }
        return false
    }

    private static func trimmed(_ data: Data) -> [UInt8] {
        let white: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D, 0x0B, 0x0C]
        var bytes = Array(data)
        while let last = bytes.last, white.contains(last) {
            bytes.removeLast()
        }
        while let first = bytes.first, white.contains(first) {
            bytes.removeFirst()
        }
        return bytes
    }
}
