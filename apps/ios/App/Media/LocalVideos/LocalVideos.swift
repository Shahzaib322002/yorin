import Foundation
import MangaCore
import MediaCore
import UniformTypeIdentifiers

/// Videos on the device, in `Documents/local/videos` (the Files app shows the folder as On My iPhone →
/// Yorin → local → videos): a local media source like a shared folder, but the files are already here — no
/// server, no download, no tracking. A video file is a movie-like title with one episode whose `url` is its
/// path in the folder (`/Movie.mkv`); the player opens the file itself. Mirrors the shares
/// (`App/Media/Shares/`). Subfolders are not listed: only the files directly in the folder.
enum LocalVideos {
    /// The fixed source id, so the folder is one source whatever the device.
    static let sourceID: Int64 = SourceID.generate(name: "Local videos", lang: "other")
    /// "Local files", as the library's source chip and Sources show it.
    static let name = "Local files"

    /// `Documents/local/videos` (the manga local source's folder, plus `videos`).
    static var defaultRoot: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("local/videos", isDirectory: true)
    }

    /// The video extensions the folder scans for.
    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "mkv", "webm", "avi"]

    /// The picker's types: the movie types plus the ones iOS doesn't know as movies.
    static var contentTypes: [UTType] {
        [
            UTType.movie,
            UTType(filenameExtension: "mkv"),
            UTType(filenameExtension: "webm"),
            UTType(filenameExtension: "avi"),
        ].compactMap(\.self)
    }

    /// Whether a source id is this folder.
    static func isLocalVideo(_ sourceID: Int64) -> Bool {
        sourceID == Self.sourceID
    }

    /// The folder's video files, natural order, subtitles with the video's base name attached
    /// (`ShareListing.build`): the folder is created when it doesn't exist yet.
    static func entries(root: URL = defaultRoot) -> [ShareEntry] {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey]
        )) ?? []
        let raw: [ShareRawEntry] = urls.compactMap { url in
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            // Videos and their subtitles both go to `ShareListing.build`: it keeps the videos and attaches
            // the subtitle files with the same base name to them.
            guard values?.isDirectory == false,
                  videoExtensions.contains(url.pathExtension.lowercased())
                    || ShareListing.subtitleExtensions.contains(url.pathExtension.lowercased())
            else { return nil }
            return ShareRawEntry(
                name: url.lastPathComponent, folder: false, size: values?.fileSize.map(Int64.init)
            )
        }
        return ShareListing.build(folder: "/", raw)
    }

    /// The file for a stored path (`/Movie.mkv`).
    static func fileURL(for path: String, root: URL = defaultRoot) -> URL {
        root.appendingPathComponent(path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
    }

    /// The player's loader for a local video: the file itself, its container sniffed from the name, and the
    /// subtitles next to it. The path is the episode's stored url. The folder is listed again so the subtitles
    /// are the ones next to the file now.
    nonisolated static func loader(root: URL = defaultRoot) -> MediaPlaybackBuilder.StreamLoader {
        { path, _ in
            let entry = entries(root: root).first { $0.path == path }
            let url = fileURL(for: path, root: root).absoluteString
            let subtitles = (entry?.subtitles ?? []).map { sub in
                SubtitleRef(
                    url: fileURL(for: sub.path, root: root).absoluteString,
                    label: sub.lang ?? sub.name,
                    lang: sub.lang,
                    format: sub.format
                )
            }
            return [MediaStream(
                url: url,
                quality: nil,
                label: entry?.name ?? ShareListing.lastSegment(path),
                container: StreamContainer.sniff(url),
                kind: .raw,
                subtitles: subtitles
            )]
        }
    }

    /// Moves a picked file into the folder (a rename on the same volume, so no second copy); copies when a
    /// move isn't possible. A name already in the folder gets " (2)", " (3)"… The caller holds the
    /// security-scoped access while this runs. Throws when the file can't be read or written.
    static func importFile(from url: URL, to root: URL = defaultRoot) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let destination = root.appendingPathComponent(uniqueName(url.lastPathComponent, in: root))
        do {
            try FileManager.default.moveItem(at: url, to: destination)
        } catch {
            try FileManager.default.copyItem(at: url, to: destination)
        }
        return destination
    }

    /// A name free in the folder: the name itself, or "Name (2).mkv", "Name (3).mkv"…
    static func uniqueName(_ name: String, in root: URL) -> String {
        let stem = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = name
        var n = 2
        while FileManager.default.fileExists(atPath: root.appendingPathComponent(candidate).path) {
            candidate = ext.isEmpty ? "\(stem) (\(n))" : "\(stem) (\(n)).\(ext)"
            n += 1
        }
        return candidate
    }
}
