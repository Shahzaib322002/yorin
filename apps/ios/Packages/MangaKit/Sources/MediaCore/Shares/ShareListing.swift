import Foundation

/// A subtitle file next to a video with the same base name (`Movie.srt`, `Movie.en.srt`).
public struct ShareSubtitle: Sendable, Hashable {
    public var name: String
    public var path: String
    /// The part between the video's base name and the extension (`en` in `Movie.en.srt`).
    public var lang: String?

    /// `srt`, `ass` (also for `.ssa`) or `vtt`.
    public var format: String {
        let ext = ShareListing.fileExtension(name) ?? ""
        return ext == "ssa" ? "ass" : ext
    }
}

/// A folder or a video file in a share. `path` is the decoded path inside the share (`/Movies/Alien.mkv`).
public struct ShareEntry: Sendable, Hashable, Identifiable {
    public var name: String
    public var path: String
    public var folder: Bool
    public var size: Int64?
    public var subtitles: [ShareSubtitle]

    public var id: String {
        path
    }

    /// The title a video gets in the library.
    public var title: String {
        folder ? name : ShareListing.fileTitle(name)
    }

    public init(name: String, path: String, folder: Bool, size: Int64?, subtitles: [ShareSubtitle] = []) {
        self.name = name
        self.path = path
        self.folder = folder
        self.size = size
        self.subtitles = subtitles
    }
}

/// One entry as a server lists it, before the rules.
public struct ShareRawEntry: Sendable, Hashable {
    public var name: String
    public var folder: Bool
    public var size: Int64?

    public init(name: String, folder: Bool, size: Int64?) {
        self.name = name
        self.folder = folder
        self.size = size
    }
}

/// The folder rules every platform shares (WebDAV and SMB): hidden entries are left out, folders and video files show
/// (folders first, natural sort by name), subtitles with the video's base name ride along with it, and a file's title
/// is cleaned up from its name.
public enum ShareListing {
    public static let videoExtensions: Set<String> = ["mkv", "mp4", "webm", "avi", "m4v", "mov", "ts"]
    public static let subtitleExtensions: Set<String> = ["srt", "ass", "ssa", "vtt"]
    /// NAS bookkeeping folders, left out like dot files.
    static let hidden: Set<String> = [
        "@eadir", "#recycle", "#snapshot", "$recycle.bin", "system volume information", "lost+found",
    ]

    /// The lower-cased extension after the last dot.
    public static func fileExtension(_ name: String) -> String? {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return nil }
        let ext = name[name.index(after: dot)...]
        return ext.isEmpty ? nil : ext.lowercased()
    }

    static func stem(_ name: String) -> String {
        guard fileExtension(name) != nil, let dot = name.lastIndex(of: ".") else { return name }
        return String(name[..<dot])
    }

    public static func isVideo(_ name: String) -> Bool {
        fileExtension(name).map(videoExtensions.contains) ?? false
    }

    public static func isSubtitle(_ name: String) -> Bool {
        fileExtension(name).map(subtitleExtensions.contains) ?? false
    }

    public static func isHidden(_ name: String) -> Bool {
        name.hasPrefix(".") || hidden.contains(name.lowercased())
    }

    /// `folder` + `/` + `name` (`/` is the root).
    public static func childPath(_ folder: String, _ name: String) -> String {
        var base = folder
        while base.hasSuffix("/") {
            base.removeLast()
        }
        return base + "/" + name
    }

    /// The parent folder of a path (`/` for a top-level entry).
    public static func parentPath(_ path: String) -> String {
        var p = path
        while p.hasSuffix("/") {
            p.removeLast()
        }
        guard let slash = p.lastIndex(of: "/"), slash != p.startIndex else { return "/" }
        return String(p[..<slash])
    }

    public static func lastSegment(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? ""
    }

    /// Applies the rules to a folder's raw entries.
    public static func build(folder: String, _ raw: [ShareRawEntry]) -> [ShareEntry] {
        let visible = raw.filter { !isHidden($0.name) }
        let subs = visible.filter { !$0.folder && isSubtitle($0.name) }
            .sorted { naturalLess($0.name, $1.name) }
        let folders = visible.filter(\.folder)
            .map { ShareEntry(name: $0.name, path: childPath(folder, $0.name), folder: true, size: nil) }
            .sorted { naturalLess($0.name, $1.name) }
        let videos = visible.filter { !$0.folder && isVideo($0.name) }
            .map { video -> ShareEntry in
                let base = stem(video.name)
                let subtitles = subs.compactMap { sub -> ShareSubtitle? in
                    guard let lang = subtitleLang(video: base, sub: stem(sub.name)) else { return nil }
                    return ShareSubtitle(name: sub.name, path: childPath(folder, sub.name), lang: lang)
                }
                return ShareEntry(
                    name: video.name,
                    path: childPath(folder, video.name),
                    folder: false,
                    size: video.size,
                    subtitles: subtitles
                )
            }
            .sorted { naturalLess($0.name, $1.name) }
        return folders + videos
    }

    /// `.some(lang)` when a subtitle's base name belongs to the video's (equal, or the video's plus `.lang…`),
    /// case-insensitively.
    private static func subtitleLang(video: String, sub: String) -> String?? {
        let v = video.lowercased()
        let s = sub.lowercased()
        if s == v {
            return .some(nil)
        }
        guard s.hasPrefix(v + ".") else { return nil }
        let rest = String(sub.dropFirst(video.count + 1))
        let lang = rest.split(separator: ".", omittingEmptySubsequences: false).first.map(String.init) ?? ""
        return .some(lang.isEmpty ? nil : lang)
    }

    /// The entries whose name contains `query` (case-insensitive); a blank query keeps them all.
    public static func search(_ entries: [ShareEntry], _ query: String) -> [ShareEntry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return entries }
        return entries.filter { $0.name.lowercased().contains(q) }
    }

    /// Natural order on names: lower-cased, digit runs compared as numbers ("Episode 2" before "Episode 10"), other
    /// runs by Unicode scalar; ties broken by the raw names.
    public static func naturalLess(_ a: String, _ b: String) -> Bool {
        naturalCompare(a, b) < 0
    }

    public static func naturalCompare(_ a: String, _ b: String) -> Int {
        let ca = chunks(a.lowercased())
        let cb = chunks(b.lowercased())
        for (x, y) in zip(ca, cb) {
            let order: Int
            if x.digit, y.digit {
                let nx = x.text.drop { $0 == "0" }
                let ny = y.text.drop { $0 == "0" }
                order = nx.count != ny.count ? (nx.count < ny.count ? -1 : 1) : scalarCompare(String(nx), String(ny))
            } else {
                order = scalarCompare(x.text, y.text)
            }
            if order != 0 {
                return order
            }
        }
        if ca.count != cb.count {
            return ca.count < cb.count ? -1 : 1
        }
        return scalarCompare(a, b)
    }

    private static func scalarCompare(_ a: String, _ b: String) -> Int {
        let x = Array(a.unicodeScalars).map(\.value)
        let y = Array(b.unicodeScalars).map(\.value)
        if x == y {
            return 0
        }
        return x.lexicographicallyPrecedes(y) ? -1 : 1
    }

    private static func chunks(_ s: String) -> [(digit: Bool, text: String)] {
        var out: [(digit: Bool, text: String)] = []
        for scalar in s.unicodeScalars {
            let digit = ("0" ... "9").contains(scalar)
            if let last = out.last, last.digit == digit {
                out[out.count - 1].text.unicodeScalars.append(scalar)
            } else {
                out.append((digit, String(scalar)))
            }
        }
        return out
    }

    /// Words that end a release name's title part (resolution, source, codec).
    static let stop: Set<String> = [
        "2160p", "1440p", "1080p", "1080i", "720p", "576p", "480p", "360p", "4k", "uhd", "hdr", "hdr10", "bluray",
        "bdrip", "brrip", "bdremux", "remux", "web-dl", "webdl", "webrip", "hdtv", "dvdrip", "x264", "x265", "h264",
        "h265", "hevc", "xvid",
    ]

    /// A title from a video's file name: `Alien.1979.Directors.Cut.1080p.BluRay.x264-GROUP.mkv` → `Alien (1979)`,
    /// `Some_Show_S01E02_The_Pilot.mkv` → `Some Show S01E02`. Bracketed parts go; the words split on spaces, dots
    /// and underscores; the title ends at a year (kept as `(1979)`), an `S01E02` tag (kept) or a release word
    /// (dropped), never at the first word.
    public static func fileTitle(_ name: String) -> String {
        let base = isVideo(name) ? stem(name) : name
        let chars = Array(base)
        var cleaned = ""
        var i = 0
        while i < chars.count {
            let close: Character? = chars[i] == "[" ? "]" : (chars[i] == "{" ? "}" : nil)
            if let close, let end = chars[(i + 1)...].firstIndex(of: close) {
                cleaned.append(" ")
                i = end + 1
                continue
            }
            cleaned.append(chars[i])
            i += 1
        }
        let words = cleaned.split(whereSeparator: { $0 == " " || $0 == "." || $0 == "_" }).map(String.init)
        var kept: [String] = []
        var tail: String?
        for (index, word) in words.enumerated() {
            if index > 0 {
                var bare = Substring(word)
                if bare.hasPrefix("(") { bare = bare.dropFirst() }
                if bare.hasSuffix(")") { bare = bare.dropLast() }
                if bare.count == 4, bare.allSatisfy(\.isASCIIDigit), let year = Int(bare), (1900 ... 2099).contains(year) {
                    tail = "(\(year))"
                    break
                }
                if let (season, episode) = episodeTag(word) {
                    tail = String(format: "S%02dE%02d", season, episode)
                    break
                }
                let lower = word.lowercased()
                let head = lower.split(separator: "-", omittingEmptySubsequences: false).first.map(String.init) ?? ""
                if stop.contains(lower) || stop.contains(head) {
                    break
                }
            }
            kept.append(word)
        }
        let title = kept.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -–_."))
        if title.isEmpty {
            return base.trimmingCharacters(in: .whitespaces)
        }
        return tail.map { "\(title) \($0)" } ?? title
    }

    /// `S01E02` / `s2e3` → (1, 2) / (2, 3).
    private static func episodeTag(_ word: String) -> (Int, Int)? {
        let lower = word.lowercased()
        guard lower.hasPrefix("s"), let e = lower.dropFirst().firstIndex(of: "e") else { return nil }
        let season = lower[lower.index(after: lower.startIndex) ..< e]
        let episode = lower[lower.index(after: e)...]
        guard (1 ... 2).contains(season.count), (1 ... 3).contains(episode.count),
              season.allSatisfy(\.isASCIIDigit), episode.allSatisfy(\.isASCIIDigit),
              let s = Int(season), let n = Int(episode) else { return nil }
        return (s, n)
    }
}
