import CryptoKit
import Foundation
import UIKit

// Shared cover thumbnails (backend/README.md, "v4"): a source's cover often only loads with that
// source's headers, so each app publishes a small JPEG of the cover it shows, keyed by series.

/// Paths, URLs and the display order of the `covers` bucket.
enum FriendsCoverPath {
    static let bucket = "covers"
    static let maxWidth: CGFloat = 300
    static let quality: CGFloat = 0.7

    /// A series key as the bucket accepts it: 32 lowercase hex characters.
    static func isValidKey(_ key: String) -> Bool {
        key.count == 32 && key.allSatisfy { ("0" ... "9").contains($0) || ("a" ... "f").contains($0) }
    }

    /// `covers/<key>.jpg`, for the upload request.
    static func objectPath(_ key: String) -> String {
        "\(bucket)/\(key).jpg"
    }

    /// The public URL, with `?v=` when the version is known (it busts image caches).
    static func publicURL(base: URL, key: String, version: String? = nil) -> String {
        let url = base.absoluteString + "/storage/v1/object/public/\(objectPath(key))"
        return version.map { "\(url)?v=\($0)" } ?? url
    }

    /// First 8 hex characters of the SHA-256 of the JPEG.
    static func version(of jpeg: Data) -> String {
        String(SHA256.hash(data: jpeg).map { String(format: "%02x", $0) }.joined().prefix(8))
    }

    static func isStorageURL(_ url: String) -> Bool {
        url.contains("/storage/v1/object/public/\(bucket)/")
    }

    /// What to try, in order: the shared thumbnail (as sent, or derived from the key), then the
    /// original URL. Empty means the placeholder.
    static func candidates(key: String?, coverURL: String?, base: URL?) -> [String] {
        var urls: [String] = []
        if let coverURL, isStorageURL(coverURL) {
            urls.append(coverURL)
        } else if let key, isValidKey(key), let base {
            urls.append(publicURL(base: base, key: key))
        }
        if let coverURL, !coverURL.isEmpty, !urls.contains(coverURL) {
            urls.append(coverURL)
        }
        return urls
    }

    /// The title's initials for the placeholder: first letters of the first two words.
    static func initials(_ title: String) -> String {
        let words = title.split { !$0.isLetter && !$0.isNumber }
        return words.prefix(2).compactMap(\.first).map { String($0).uppercased() }.joined()
    }

    /// A stable hue (0…1) for the placeholder gradient.
    static func hue(_ title: String) -> Double {
        let digest = SHA256.hash(data: Data(title.utf8))
        let value = digest.prefix(2).reduce(0) { $0 << 8 | Int($1) }
        return Double(value % 360) / 360
    }
}

/// What this device uploaded: per series key, the cover it was made from and its public URL.
struct CoverUploadState: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        var fingerprint: String
        var url: String
    }

    var entries: [String: Entry] = [:]

    /// Upload when nothing was uploaded for the key, or the local cover changed since.
    func needsUpload(key: String, fingerprint: String) -> Bool {
        entries[key]?.fingerprint != fingerprint
    }

    func url(for key: String) -> String? {
        entries[key]?.url
    }
}

/// A series whose cover may need publishing: its key, the cover the app shows (custom or the
/// source's) and the referer that cover loads with.
struct CoverCandidate: Equatable, Sendable {
    var key: String
    var localURL: String
    var referer: String?
}

/// Uploads a thumbnail. `FriendsClient` does it against the storage API.
protocol CoverUploadService: Sendable {
    /// Uploads (upserts) the JPEG and returns its public URL with the version.
    func uploadCover(key: String, jpeg: Data) async throws -> String
}

extension FriendsClient: CoverUploadService {
    func uploadCover(key: String, jpeg: Data) async throws -> String {
        guard FriendsCoverPath.isValidKey(key) else { throw FriendsError.invalidResponse }
        _ = try await authorized(
            "/storage/v1/object/\(FriendsCoverPath.objectPath(key))",
            method: "POST",
            body: jpeg,
            headers: ["Content-Type": "image/jpeg", "x-upsert": "true"]
        )
        return FriendsCoverPath.publicURL(base: baseURL, key: key, version: FriendsCoverPath.version(of: jpeg))
    }
}

/// Publishes covers and remembers what it published (per device, in Application Support).
actor CoverPublisher {
    typealias ImageSource = @Sendable (_ url: String, _ referer: String?) async throws -> UIImage

    static let shared = CoverPublisher()
    static let maxUploadsPerRun = 30

    private let file: URL
    private let images: ImageSource
    private var state: CoverUploadState?

    init(
        file: URL? = nil,
        images: @escaping ImageSource = { try await ImageLoader.shared.image(for: $0, referer: $1) }
    ) {
        self.file = file ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FriendsLeague/covers.json")
        self.images = images
    }

    /// The public URL per key for the candidates: uploaded now when needed (at most 30 per
    /// run), else from earlier runs. Keys missing from the result keep their original URL.
    func publish(_ candidates: [CoverCandidate], service: any CoverUploadService) async -> [String: String] {
        var current = load()
        var result: [String: String] = [:]
        var uploads = 0
        var seen = Set<String>()
        for candidate in candidates where seen.insert(candidate.key).inserted {
            guard FriendsCoverPath.isValidKey(candidate.key) else { continue }
            if !current.needsUpload(key: candidate.key, fingerprint: candidate.localURL) {
                result[candidate.key] = current.url(for: candidate.key)
                continue
            }
            guard uploads < Self.maxUploadsPerRun else { continue }
            uploads += 1
            guard let image = try? await images(candidate.localURL, candidate.referer),
                  let jpeg = Self.thumbnail(image),
                  let url = try? await service.uploadCover(key: candidate.key, jpeg: jpeg) else { continue }
            current.entries[candidate.key] = .init(fingerprint: candidate.localURL, url: url)
            result[candidate.key] = url
        }
        if uploads > 0 {
            save(current)
        }
        return result
    }

    func uploaded() -> CoverUploadState {
        load()
    }

    /// At most 300 px wide (never upscaled), JPEG quality 0.7.
    static func thumbnail(_ image: UIImage) -> Data? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, FriendsCoverPath.maxWidth / size.width)
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: FriendsCoverPath.quality)
    }

    private func load() -> CoverUploadState {
        if let state {
            return state
        }
        let loaded = (try? Data(contentsOf: file))
            .flatMap { try? JSONDecoder().decode(CoverUploadState.self, from: $0) }
        state = loaded ?? CoverUploadState()
        return state ?? CoverUploadState()
    }

    private func save(_ updated: CoverUploadState) {
        state = updated
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        if let data = try? JSONEncoder().encode(updated) {
            try? data.write(to: file, options: .atomic)
        }
    }
}
