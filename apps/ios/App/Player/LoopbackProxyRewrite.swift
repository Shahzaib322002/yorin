import Foundation
import MediaCore

/// The loopback proxy's URL scheme and playlist rewriting, kept pure for tests.
///
/// A proxied URL is `http://127.0.0.1:<port>/<route>/<base64url of the upstream URL>/<last path component>`. The
/// route names the header set to send upstream; the trailing name keeps the extension, which AVPlayer uses to tell
/// playlists from segments.
enum LoopbackProxyURL {
    static func make(upstream: URL, route: String, port: UInt16) -> URL {
        let encoded = Data(upstream.absoluteString.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        // A DASH manifest is answered as HLS, so it carries the HLS extension too.
        let name = upstream.lastPathComponent.isEmpty || upstream.lastPathComponent == "/"
            ? "index" : upstream.pathExtension.lowercased() == "mpd" ? "index.m3u8" : upstream.lastPathComponent
        let safeName = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "index"
        return URL(string: "http://127.0.0.1:\(port)/\(route)/\(encoded)/\(safeName)")!
    }

    /// The route and upstream URL from a request path, or nil when it is not one of ours.
    static func parse(path: String) -> (route: String, upstream: URL)? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }
        var base64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64), let text = String(data: data, encoding: .utf8),
              let url = URL(string: text)
        else { return nil }
        return (String(parts[0]), url)
    }
}

enum HLSProxyRewriter {
    /// Whether a response looks like an HLS playlist, by content type or URL, before its body is read.
    static func mayBePlaylist(contentType: String?, url: URL) -> Bool {
        let type = (contentType ?? "").lowercased()
        if type.contains("mpegurl") {
            return true
        }
        let ext = url.pathExtension.lowercased()
        if ext == "m3u8" || ext == "m3u" || ext == "mpd" || type.contains("dash+xml") {
            return true
        }
        // Some hosts serve playlists as text/plain or with no type at all.
        return type.isEmpty || type.hasPrefix("text/") || type.contains("octet-stream") && ext.isEmpty
    }

    static func isPlaylist(_ data: Data) -> Bool {
        let head = data.prefix(16)
        let trimmed = head.drop { $0 == 0xEF || $0 == 0xBB || $0 == 0xBF || $0 == 0x20 || $0 == 0x0A || $0 == 0x0D }
        return trimmed.starts(with: Data("#EXTM3U".utf8))
    }

    /// Rewrites every URI in a playlist (segment and variant lines, and `URI="…"` attributes) to an absolute
    /// upstream URL resolved against `playlistURL`, then through `proxy`. `data:` and key-system URIs (`skd://`)
    /// are left alone.
    static func rewrite(_ playlist: String, playlistURL: URL, proxy: (URL) -> URL) -> String {
        let base = playlistURL.absoluteString
        let lines = playlist.replacingOccurrences(of: "\r\n", with: "\n").split(
            separator: "\n",
            omittingEmptySubsequences: false
        )
        return lines.map { raw -> String in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                return ""
            }
            if line.hasPrefix("#") {
                return rewriteAttributes(line, base: base, proxy: proxy)
            }
            return rewriteURI(line, base: base, proxy: proxy)
        }
        .joined(separator: "\n")
    }

    private static func rewriteURI(_ reference: String, base: String, proxy: (URL) -> URL) -> String {
        let lower = reference.lowercased()
        guard !lower.hasPrefix("data:"), !lower.hasPrefix("skd:") else { return reference }
        let absolute = HLSMasterParser.resolve(reference, against: base)
        guard let url = URL(string: absolute), let scheme = url.scheme?.lowercased(),
              ["http", "https", "file"].contains(scheme)
        else { return reference }
        return proxy(url).absoluteString
    }

    private static func rewriteAttributes(_ line: String, base: String, proxy: (URL) -> URL) -> String {
        guard let start = line.range(of: "URI=\""),
              let end = line[start.upperBound...].firstIndex(of: "\"") else { return line }
        let reference = String(line[start.upperBound ..< end])
        let replaced = rewriteURI(reference, base: base, proxy: proxy)
        return line[..<start.upperBound] + replaced + line[end...]
    }
}
