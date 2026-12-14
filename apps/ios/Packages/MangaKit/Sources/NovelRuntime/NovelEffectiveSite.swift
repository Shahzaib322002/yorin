import Foundation

/// The site a plugin's addresses really belong to. A plugin whose base address is a setting declares a placeholder
/// (`https://example.invalid`); Open in browser, the check window's fallback, image and download `Referer`s and the
/// cookie scope must use the real one (docs/NOVELS_PLAN.md, "Browser mode"; desktop: `effective_site_from`).
public enum NovelEffectiveSite {
    /// A host that never resolves (`*.invalid`, `*.example`, `*.test`, `*.localhost`).
    public static func isPlaceholder(host: String) -> Bool {
        let host = host.lowercased()
        return [".invalid", ".example", ".test", ".localhost"].contains { host.hasSuffix($0) }
            || ["invalid", "example", "test", "localhost"].contains(host)
    }

    /// The declared site unless it is a placeholder; else the origin of the first real absolute address in `known`
    /// (the novel's, the candidate's, the file's, in that order); else the first real host the plugin used; else the
    /// declared one.
    public static func site(declared: String, known: [String], usedHosts: [String]) -> String {
        if let url = URL(string: declared), isReal(url) {
            return declared
        }
        for address in known {
            if let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), isReal(url),
               let origin = origin(of: url) {
                return origin
            }
        }
        if let host = usedHosts.first(where: { !isPlaceholder(host: $0) && !$0.isEmpty }) {
            return "https://\(host)"
        }
        return declared
    }

    private static func isReal(_ url: URL) -> Bool {
        guard let host = url.host(percentEncoded: false), !host.isEmpty else { return false }
        return !isPlaceholder(host: host)
    }

    private static func origin(of url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), let host = url.host(percentEncoded: false) else { return nil }
        let bracketed = host.contains(":") ? "[\(host)]" : host
        return "\(scheme)://\(bracketed)" + (url.port.map { ":\($0)" } ?? "")
    }
}
