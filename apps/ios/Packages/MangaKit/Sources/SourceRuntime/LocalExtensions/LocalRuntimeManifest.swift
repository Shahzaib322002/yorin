import CryptoKit
import Foundation

/// The extension runtime as a download (docs/ios-on-device-extensions.md, "Size and speed"): a signed manifest names
/// one zip per target (`home/`, the Java runtime, and `jars/`, the extension host), with its size and SHA-256. The
/// manifest is checked against an Ed25519 key built into the app, and the zip against the manifest, before anything
/// in it is unpacked or loaded. Made by tools/ios-runtime/package.sh.
public struct LocalRuntimeManifest: Codable, Hashable, Sendable {
    public struct Archive: Codable, Hashable, Sendable {
        /// Absolute, or relative to the manifest's address.
        public var url: String
        public var size: Int64
        public var sha256: String
        /// What it takes unpacked.
        public var installedSize: Int64
    }

    public var format: Int
    public var version: String
    /// `device` and `simulator`.
    public var archives: [String: Archive]

    /// The signed form that is downloaded: the manifest's exact bytes and their signature, both base64.
    public struct Envelope: Codable, Sendable {
        public var manifest: String
        public var signature: String
    }

    public enum Failure: Error, Equatable, LocalizedError {
        case malformed
        case badSignature
        case unsupportedFormat(Int)
        case noArchive(String)
        case sizeMismatch
        case checksumMismatch
        case unsafePath(String)

        public var errorDescription: String? {
            switch self {
            case .malformed: "The runtime's description couldn't be read."
            case .badSignature: "The runtime isn't signed with Yorin's key."
            case let .unsupportedFormat(format): "This runtime (format \(format)) needs a newer Yorin."
            case let .noArchive(target): "There's no runtime for this device (\(target))."
            case .sizeMismatch: "The download is incomplete."
            case .checksumMismatch: "The download doesn't match the signed runtime."
            case let .unsafePath(path): "The runtime has a file outside its folder: \(path)"
            }
        }
    }

    public static let supportedFormat = 1

    /// The manifest in `envelope`, once its signature checks out against `publicKey` (raw 32 bytes).
    public static func verified(envelope data: Data, publicKey: Data) throws -> LocalRuntimeManifest {
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
              let bytes = Data(base64Encoded: envelope.manifest),
              let signature = Data(base64Encoded: envelope.signature)
        else { throw Failure.malformed }
        guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey),
              key.isValidSignature(signature, for: bytes)
        else { throw Failure.badSignature }
        guard let manifest = try? JSONDecoder().decode(LocalRuntimeManifest.self, from: bytes) else { throw Failure.malformed }
        guard manifest.format == supportedFormat else { throw Failure.unsupportedFormat(manifest.format) }
        return manifest
    }

    public func archive(for target: String) throws -> Archive {
        guard let archive = archives[target] else { throw Failure.noArchive(target) }
        return archive
    }

    /// The archive's address, resolved against the manifest's.
    public static func url(of archive: Archive, manifestURL: URL) -> URL? {
        URL(string: archive.url, relativeTo: manifestURL)?.absoluteURL
    }

    /// Lowercase hex SHA-256 of a file, read in pieces.
    public static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Checks a downloaded archive against this entry: size, then SHA-256.
    public static func check(_ file: URL, against archive: Archive) throws {
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? -1
        guard size == archive.size else { throw Failure.sizeMismatch }
        guard try sha256(of: file) == archive.sha256.lowercased() else { throw Failure.checksumMismatch }
    }

    /// Unpacks a checked archive into `folder` (created; nothing outside it is written).
    public static func unpack(_ file: URL, into folder: URL) throws {
        let zip = try ZipArchive(data: Data(contentsOf: file, options: .alwaysMapped))
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let root = folder.standardizedFileURL.path
        for path in zip.entries.keys.sorted() where !path.hasSuffix("/") {
            let parts = path.split(separator: "/")
            guard !path.hasPrefix("/"), !parts.contains(".."), !parts.isEmpty else { throw Failure.unsafePath(path) }
            let target = folder.appendingPathComponent(path).standardizedFileURL
            guard target.path.hasPrefix(root + "/") else { throw Failure.unsafePath(path) }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard let data = try zip.contents(of: path) else { continue }
            try data.write(to: target)
        }
    }
}
