import CryptoKit
import Foundation

/// The bundled copy of `shared/novel-runtime/dist/`. `apps/ios/scripts/sync-novel-runtime.sh` refreshes the
/// copies; a test fails when they differ from `dist/SHA256SUMS`.
public enum NovelScripts {
    public static let fileNames = ["prelude.js", "vendor.js", "runtime.js"]

    public static func source(_ name: String) -> String {
        let base = (name as NSString).deletingPathExtension
        guard let url = Bundle.module.url(forResource: base, withExtension: "js"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return "" }
        return text
    }

    /// Lower-case hex SHA-256 of a bundled file.
    public static func sha256(of name: String) -> String {
        sha256Hex(Data(source(name).utf8))
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
