import CryptoKit
import Foundation

/// The bundled copy of the extension repo's `sdk/media/media-prelude.js` (mediaApi 1).
/// `scripts/sync-media-prelude.sh` refreshes it; a test checks it against its pin.
public enum MediaPrelude {
    /// The prelude level this app implements.
    public static let mediaApi = 1

    /// The script text. Loaded once.
    public static let source: String = {
        guard let url = Bundle.module.url(forResource: "media-prelude", withExtension: "js"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return "" }
        return text
    }()

    /// The pin copied with it (`media-prelude.sha256` in the extension repo).
    public static let pinnedSHA256: String = {
        guard let url = Bundle.module.url(forResource: "media-prelude", withExtension: "sha256"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return "" }
        return text.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
    }()

    /// SHA-256 of the bundled script.
    public static var sha256: String {
        sha256Hex(Data(source.utf8))
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
