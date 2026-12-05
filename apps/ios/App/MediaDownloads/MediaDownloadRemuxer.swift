import AVFoundation
import Foundation
import MediaCore

/// Why a finished HLS download could not be turned into one file.
enum MediaDownloadRemuxError: Error, LocalizedError {
    /// The local playlist is gone (the download was deleted mid-remux).
    case missingPlaylist
    /// AVFoundation will not open the local playlist (protected, live, or a form it cannot read).
    case notPlayable
    /// No export session for this asset and preset.
    case unsupported
    /// The export ran but left no file behind.
    case noOutput

    var errorDescription: String? {
        switch self {
        case .missingPlaylist: "The downloaded playlist is missing."
        case .notPlayable: "The downloaded stream cannot be opened for remuxing."
        case .unsupported: "This stream cannot be remuxed on this device."
        case .noOutput: "Remuxing finished without producing a file."
        }
    }
}

/// Turns a finished HLS download into one `video.mp4` in the same folder, so the player opens a plain file
/// instead of a segmented playlist served through the loopback proxy. AVFoundation only: the app has no ffmpeg,
/// and the export re-encodes nothing — the segments' streams are copied into the MP4 container.
///
/// The export starts from the download's entry playlist (the local master when there is one, so variant and
/// audio selection is the asset's job; the media playlist itself when the download was a single playlist).
/// Anything the export cannot handle — an AES-128 key it cannot fetch, a separate audio rendition it cannot
/// join, fMP4 segments without a usable init segment — throws, and the caller keeps the segmented copy.
struct MediaDownloadRemuxer {
    /// The single file a remuxed download plays from, relative to the episode's folder.
    static let outputPath = "video.mp4"

    /// Only HLS downloads (whose entry is a playlist) can be remuxed.
    static func isEligible(entryPath: String?) -> Bool {
        entryPath?.hasSuffix(".m3u8") == true
    }

    /// Exports the entry playlist to `video.mp4` in `folder`. Removes a stale `video.mp4` first: an export
    /// session refuses to write over an existing file. Throws on any failure; the segmented files are untouched.
    ///
    /// The playlist is read over local HTTP through the loopback proxy, not as a file URL: AVFoundation does
    /// not open a local file playlist reliably — the player serves downloaded HLS through the same proxy for
    /// the same reason — and a file-URL export fails here while the segments sit on disk untouched. If the
    /// proxy cannot start, the file URL is the fallback.
    func remux(folder: URL, entryPath: String) async throws -> URL {
        let playlist = folder.appendingPathComponent(entryPath)
        guard FileManager.default.fileExists(atPath: playlist.path) else {
            throw MediaDownloadRemuxError.missingPlaylist
        }
        let assetURL: URL
        if let proxied = try? await LoopbackProxy.shared.url(for: playlist, headers: [:]) {
            assetURL = proxied
        } else {
            assetURL = playlist
        }
        let asset = AVURLAsset(url: assetURL)
        guard try await asset.load(.isPlayable) else {
            throw MediaDownloadRemuxError.notPlayable
        }
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw MediaDownloadRemuxError.unsupported
        }
        let output = folder.appendingPathComponent(Self.outputPath)
        try? FileManager.default.removeItem(at: output)
        session.outputURL = output
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = false
        try await session.export()
        guard FileManager.default.fileExists(atPath: output.path) else {
            throw MediaDownloadRemuxError.noOutput
        }
        return output
    }

    /// The queue item after a successful remux: the player opens `video.mp4`, the only file it must fetch.
    /// Subtitles are untouched — they still live under `subs/` and are still listed on the item.
    static func applyRemux(to item: MediaDownloadItem, folder: URL, mp4Size: Int64) -> MediaDownloadItem {
        var item = item
        let output = folder.appendingPathComponent(outputPath)
        item.entryPath = outputPath
        item.container = .mp4
        item.resources = [DownloadResource(url: output.absoluteString, path: outputPath)]
        item.done = [outputPath]
        item.bytes = mp4Size
        item.expectedBytes = mp4Size
        return item
    }

    /// Deletes the segmented download's files after a successful remux: the playlists (root and rendition
    /// folders) and every segment, key and init file, plus stale resume data. Never touches `subs/` (saved
    /// subtitles), the remuxed `video.mp4`, or anything it does not recognise.
    static func removeSegmentFiles(in folder: URL, keeping subtitlePaths: Set<String>) {
        let manager = FileManager.default
        guard let items = try? manager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey]
        ) else { return }
        for item in items {
            let name = item.lastPathComponent
            if name == "subs" || subtitlePaths.contains(name) || name == outputPath {
                continue
            }
            var isDirectory: ObjCBool = false
            guard manager.fileExists(atPath: item.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue {
                if isSegmentFolder(name) {
                    try? manager.removeItem(at: item)
                }
                continue
            }
            if name.hasPrefix(".resume-")
                || ["m3u8", "ts", "m4s", "bin", "key"].contains(item.pathExtension.lowercased()) {
                try? manager.removeItem(at: item)
            }
        }
    }

    /// A rendition folder the download plan writes: `v` for the video variant, `a0`/`a1` … for audio,
    /// `s0`/`s1` … for subtitles served as HLS renditions (not the saved `subs/` folder).
    static func isSegmentFolder(_ name: String) -> Bool {
        if name == "v" {
            return true
        }
        guard name.count > 1, name.hasPrefix("a") || name.hasPrefix("s") else { return false }
        return name.dropFirst().allSatisfy { $0.isNumber }
    }
}
