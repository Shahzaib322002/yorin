import Foundation

/// Downloaded HLS copies played from disk: the proxy answers `file:` URLs itself, with `Range` support and the
/// playlist URIs pointing back at the proxy, so AVPlayer sees an ordinary HTTP stream. Runs on the proxy queue.
extension ProxyConnection {
    func serveFile(_ url: URL, request: ProxyRequest, route: String) {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.int64Value else {
            respondError(404)
            return
        }
        let head = request.method == "HEAD"
        if LocalFileServing.isPlaylist(url) {
            guard let data = FileManager.default.contents(atPath: url.path) else {
                respondError(500)
                return
            }
            let text = String(bytes: data, encoding: .utf8) ?? ""
            let port = proxy.listenerPort
            let rewritten = Data(HLSProxyRewriter.rewrite(text, playlistURL: url) { target in
                LoopbackProxyURL.make(upstream: target, route: route, port: port)
            }.utf8)
            sendResponse(
                status: 200,
                headers: ["Content-Type": "application/vnd.apple.mpegurl"],
                length: Int64(rewritten.count)
            )
            if head {
                close()
            } else {
                send(rewritten) { [weak self] in self?.close() }
            }
            return
        }
        guard let range = LocalFileServing.range(request.header("Range"), size: size) else {
            sendResponse(status: 416, headers: ["Content-Range": "bytes */\(size)"], length: 0)
            close()
            return
        }
        var headers = ["Content-Type": LocalFileServing.contentType(url), "Accept-Ranges": "bytes"]
        let partial = request.header("Range") != nil
        if partial {
            headers["Content-Range"] = "bytes \(range.lowerBound)-\(range.upperBound - 1)/\(size)"
        }
        sendResponse(status: partial ? 206 : 200, headers: headers, length: range.upperBound - range.lowerBound)
        guard !head, let handle = try? FileHandle(forReadingFrom: url) else {
            close()
            return
        }
        try? handle.seek(toOffset: UInt64(range.lowerBound))
        pump(handle, remaining: range.upperBound - range.lowerBound)
    }

    /// Sends the file a chunk at a time, the next one once the last has gone out.
    private func pump(_ handle: FileHandle, remaining: Int64) {
        guard remaining > 0, let chunk = try? handle.read(upToCount: Int(min(remaining, 1 << 20))),
              !chunk.isEmpty else {
            try? handle.close()
            close()
            return
        }
        send(chunk) { [weak self] in
            guard let self else { return }
            proxy.queue.async { self.pump(handle, remaining: remaining - Int64(chunk.count)) }
        }
    }

    private func sendResponse(status: Int, headers: [String: String], length: Int64) {
        var head = "HTTP/1.1 \(status) \(HTTPURLResponse.localizedString(forStatusCode: status))\r\n"
        var all = headers
        all["Content-Length"] = String(length)
        all["Connection"] = "close"
        for (name, value) in all.sorted(by: { $0.key < $1.key }) {
            head += "\(name): \(value)\r\n"
        }
        head += "\r\n"
        send(Data(head.utf8)) {}
    }
}

/// The pure parts of serving local files, for tests.
enum LocalFileServing {
    static func isPlaylist(_ url: URL) -> Bool {
        ["m3u8", "m3u"].contains(url.pathExtension.lowercased())
    }

    /// The byte range a `Range: bytes=a-b` header asks for (end exclusive); the whole file without one; nil when
    /// it can't be satisfied.
    static func range(_ header: String?, size: Int64) -> Range<Int64>? {
        guard let header else { return 0 ..< size }
        let spec = header.lowercased().replacingOccurrences(of: "bytes=", with: "")
            .split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        let parts = spec.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else { return 0 ..< size }
        if parts[0].isEmpty, let suffix = Int64(parts[1]) {
            let start = max(0, size - suffix)
            return start < size ? start ..< size : nil
        }
        guard let start = Int64(parts[0]), start < size else { return nil }
        let end = Int64(parts[1]).map { min($0 + 1, size) } ?? size
        return end > start ? start ..< end : nil
    }

    static func contentType(_ url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "ts": "video/mp2t"
        case "m4s", "mp4", "m4v": "video/mp4"
        case "aac": "audio/aac"
        case "m4a": "audio/mp4"
        case "vtt": "text/vtt"
        case "srt": "text/plain"
        default: "application/octet-stream"
        }
    }
}
