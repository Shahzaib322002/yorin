import Foundation
import MediaRuntime

/// The Repositories screen's input rules, apart from the network.
enum MediaRepoInput {
    enum Problem: Error, Equatable {
        case empty
        case invalid
        case duplicate
    }

    /// A pasted address as a repo URL: trimmed, `https://` added when there is no scheme, http(s) only, with a host.
    static func normalize(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let url = URL(string: withScheme),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host, host.contains(".") else { return nil }
        return url
    }

    static func validate(_ text: String, existing: [String]) -> Result<URL, Problem> {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .failure(.empty)
        }
        guard let url = normalize(text) else {
            return .failure(.invalid)
        }
        let key = comparable(url.absoluteString)
        if existing.contains(where: { comparable($0) == key }) {
            return .failure(.duplicate)
        }
        return .success(url)
    }

    static func message(_ problem: Problem) -> String {
        switch problem {
        case .empty: "Paste a repo address."
        case .invalid: "That doesn't look like a web address."
        case .duplicate: "That repo is already added."
        }
    }

    /// "Shiori" / "Zangetsu" for a repo row.
    static func formatLabel(_ kind: String) -> String {
        kind == MediaRepoFormat.zangetsu.rawValue ? "Zangetsu format · unverified" : "Shiori · verified"
    }

    private static func comparable(_ text: String) -> String {
        var value = text.lowercased()
        while value.hasSuffix("/") {
            value.removeLast()
        }
        return value.replacingOccurrences(of: "http://", with: "https://")
    }
}
