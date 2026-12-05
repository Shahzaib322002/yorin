// "Master playlist" is the HLS spec term (RFC 8216) and the name both apps share.
// swiftlint:disable inclusive_language

import Foundation
import MediaCore

/// Turns a resolved stream into a download plan: checks the stream answers (an HLS stream must return its playlist,
/// a single file a one-byte range request), picks the variant, writes the local playlists into the item's folder
/// and lists every file to fetch, subtitles included. A candidate that fails is marked in mirror health and the
/// next one is tried, the same order Play would use.
struct MediaDownloadPreparer {
    typealias Fetch = @Sendable (URL, [String: String], String?) async throws -> (Data, HTTPURLResponse?)

    var fetch: Fetch = Self.liveFetch
    var health = SharedMirrorHealth.shared

    struct Plan: Equatable {
        var stream: MediaStream
        var entryPath: String
        var resources: [DownloadResource]
        var subtitles: [SavedSubtitle]
        var expectedBytes: Int64?
        /// Local playlists to write, by path.
        var playlists: [String: String]
    }

    enum Failure: LocalizedError {
        case noStream(String?)
        /// Nothing downloadable at all: only torrents, only MKV, or no stream.
        case unavailable(DownloadSources.Unavailable)

        var errorDescription: String? {
            switch self {
            case let .noStream(reason): reason.map { "No stream that can be downloaded: \($0)" }
                ?? "No stream that can be downloaded"
            case let .unavailable(why): why.message
            }
        }
    }

    /// The first candidate that checks out. `resolve` turns a debrid placeholder into its real link first.
    func plan(
        candidates: [MediaStream],
        quality: Int?,
        subtitles: Bool,
        resolve: @Sendable (MediaStream) async throws -> MediaStream = { $0 }
    ) async throws -> Plan {
        var lastReason: String?
        for candidate in candidates {
            do {
                let stream = try await resolve(candidate)
                var plan = try await plan(stream, quality: quality)
                if subtitles {
                    addSubtitles(stream.subtitles, to: &plan)
                }
                return plan
            } catch let error as HLSDownloadError {
                lastReason = error.message
                if error != .protected, error != .live {
                    health.recordFailure(url: candidate.url)
                }
            } catch {
                lastReason = error.localizedDescription
                health.recordFailure(url: candidate.url)
            }
        }
        throw Failure.noStream(lastReason)
    }

    func plan(_ stream: MediaStream, quality: Int?) async throws -> Plan {
        guard let url = URL(string: stream.url) else { throw URLError(.badURL) }
        if stream.container == .hls {
            let (data, _) = try await fetch(url, stream.headers, nil)
            return try await hlsPlan(stream, url: url, playlist: data, quality: quality)
        }
        if url.isFileURL {
            guard FileManager.default.fileExists(atPath: url.path) else { throw URLError(.fileDoesNotExist) }
            return single(stream, expected: nil)
        }
        let probeRange = stream.container == .unknown ? "bytes=0-1023" : "bytes=0-0"
        let (head, response) = try await fetch(url, stream.headers, probeRange)
        if let status = response?.statusCode, !(200 ..< 300).contains(status) {
            throw URLError(.badServerResponse)
        }
        if stream.container == .unknown, HLSDownloadPlanText.isPlaylist(head) {
            let (data, _) = try await fetch(url, stream.headers, nil)
            return try await hlsPlan(stream, url: response?.url ?? url, playlist: data, quality: quality)
        }
        return single(stream, expected: response.flatMap(Self.totalLength))
    }

    private func single(_ stream: MediaStream, expected: Int64?) -> Plan {
        let ext = stream.container == .mp4 ? "mp4" : (URL(string: stream.url)?.pathExtension.lowercased())
            .flatMap { ["mp4", "m4v", "mov"].contains($0) ? $0 : nil } ?? "mp4"
        let path = "video.\(ext)"
        return Plan(
            stream: stream,
            entryPath: path,
            resources: [DownloadResource(url: stream.url, path: path)],
            subtitles: [],
            expectedBytes: expected,
            playlists: [:]
        )
    }

    private func hlsPlan(_ stream: MediaStream, url: URL, playlist data: Data, quality: Int?) async throws -> Plan {
        guard HLSDownloadPlanText.isPlaylist(data) else { throw URLError(.cannotParseResponse) }
        let text = HLSDownloadPlanText.string(data)
        let base = url.absoluteString
        let master = HLSMasterParser.parse(text, baseURL: base)
        guard master.isMaster else {
            let local = try HLSDownloadPlan.localize(text, baseURL: base, folder: "")
            return Plan(
                stream: stream,
                entryPath: "index.m3u8",
                resources: local.resources,
                subtitles: [],
                expectedBytes: nil,
                playlists: ["index.m3u8": local.text]
            )
        }
        guard let variant = HLSDownloadPlan.variant(master, quality: quality),
              let variantURL = URL(string: variant.url) else { throw HLSDownloadError.empty }
        let renditions = HLSDownloadPlan.renditions(master, for: variant)
        let localMaster = try HLSDownloadPlan.localMaster(
            text,
            baseURL: base,
            variant: variant,
            renditions: renditions
        )
        var plan = Plan(
            stream: stream,
            entryPath: "index.m3u8",
            resources: [],
            subtitles: [],
            expectedBytes: nil,
            playlists: ["index.m3u8": localMaster]
        )
        try await addMediaPlaylist(variantURL, folder: "v", headers: stream.headers, to: &plan)
        for (rendition, folder) in renditions {
            guard let link = rendition.url, let renditionURL = URL(string: link) else { continue }
            do {
                try await addMediaPlaylist(renditionURL, folder: folder, headers: stream.headers, to: &plan)
            } catch let error as HLSDownloadError where error == .protected {
                throw error
            } catch {
                // A rendition that won't load is left out of the local master.
                plan.playlists["index.m3u8"] = plan.playlists["index.m3u8"].map {
                    HLSDownloadPlanText.dropping(folder: folder, from: $0)
                }
            }
        }
        return plan
    }

    /// Fetches a media playlist and adds it, rewritten to `<folder>/index.m3u8`, with its files.
    private func addMediaPlaylist(_ url: URL, folder: String, headers: [String: String], to plan: inout Plan)
        async throws {
        let (body, response) = try await fetch(url, headers, nil)
        let local = try HLSDownloadPlan.localize(
            HLSDownloadPlanText.string(body),
            baseURL: (response?.url ?? url).absoluteString,
            folder: folder
        )
        plan.playlists["\(folder)/index.m3u8"] = local.text
        plan.resources += local.resources
    }

    private func addSubtitles(_ refs: [SubtitleRef], to plan: inout Plan) {
        for (index, ref) in refs.prefix(MediaDownloadSettingsLimits.subtitles).enumerated() {
            let format = ref.format?.lowercased() ?? HLSDownloadPlanText.subtitleFormat(ref.url)
            let path = "subs/\(index).\(format)"
            plan.resources.append(DownloadResource(url: ref.url, path: path))
            plan.subtitles.append(SavedSubtitle(path: path, label: ref.label, lang: ref.lang, format: format))
        }
    }

    /// The full size from `Content-Range: bytes 0-0/12345`, else the length of a whole-file answer.
    static func totalLength(_ response: HTTPURLResponse) -> Int64? {
        if let range = response.value(forHTTPHeaderField: "Content-Range"),
           let total = range.split(separator: "/").last.flatMap({ Int64($0) }) {
            return total
        }
        return response.statusCode == 200 && response.expectedContentLength > 1 ? response.expectedContentLength : nil
    }

    static let liveFetch: Fetch = { url, headers, range in
        if url.isFileURL {
            return try (Data(contentsOf: url), nil)
        }
        var request = MediaDownloadEngine.request(url, headers: headers)
        request.timeoutInterval = 20
        if let range {
            request.setValue(range, forHTTPHeaderField: "Range")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        if let status = http?.statusCode, !(200 ..< 300).contains(status) {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }
}

enum MediaDownloadSettingsLimits {
    static let subtitles = 12
}

/// Small text helpers for playlists.
enum HLSDownloadPlanText {
    static func isPlaylist(_ data: Data) -> Bool {
        let head = data.prefix(32)
        let trimmed = head.drop { $0 == 0xEF || $0 == 0xBB || $0 == 0xBF || $0 == 0x20 || $0 == 0x0A || $0 == 0x0D }
        return trimmed.starts(with: Data("#EXTM3U".utf8))
    }

    static func string(_ data: Data) -> String {
        String(bytes: data, encoding: .utf8) ?? String(bytes: data, encoding: .isoLatin1) ?? ""
    }

    /// The local master without the rendition saved in `folder`.
    static func dropping(folder: String, from master: String) -> String {
        master.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.contains("URI=\"\(folder)/index.m3u8\"") }
            .joined(separator: "\n")
    }

    /// `vtt`, `srt` or `ass` from the URL, `vtt` when unclear.
    static func subtitleFormat(_ url: String) -> String {
        let ext = (URL(string: url)?.pathExtension ?? "").lowercased()
        return ["vtt", "srt", "ass", "ssa"].contains(ext) ? ext : "vtt"
    }
}

// swiftlint:enable inclusive_language
