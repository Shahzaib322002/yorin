import Foundation
import MediaCore

/// Turns the prelude's normalised `getVideoSources` results (docs/MEDIA-HOST.md) into MediaCore's
/// `MediaStream`s for the player.
enum MediaStreamMapping {
    static func streams(from json: JSONValue) -> [MediaStream] {
        (json.array ?? []).compactMap(stream(from:))
    }

    static func stream(from json: JSONValue) -> MediaStream? {
        guard let url = json["url"]?.nonEmptyString else { return nil }
        let headers = (json["headers"]?.object ?? [:]).compactMapValues(\.string)
        return MediaStream(
            url: url,
            quality: json["quality"]?.nonEmptyString,
            label: json["label"]?.nonEmptyString,
            container: StreamContainer(rawValue: json["container"]?.string ?? "") ?? StreamContainer.sniff(url),
            headers: headers,
            kind: StreamKind(raw: json["kind"]?.string),
            audioLang: json["audioLang"]?.nonEmptyString,
            subtitles: (json["subtitles"]?.array ?? []).compactMap(subtitle(from:)),
            skips: (json["skips"]?.array ?? []).compactMap(skip(from:))
        )
    }

    static func subtitle(from json: JSONValue) -> SubtitleRef? {
        guard let url = json["url"]?.nonEmptyString else { return nil }
        let lang = json["lang"]?.nonEmptyString
        return SubtitleRef(
            url: url,
            label: json["label"]?.nonEmptyString ?? lang ?? "Subtitles",
            lang: lang,
            format: json["format"]?.nonEmptyString,
            isDefault: json["default"]?.bool
        )
    }

    /// `{type: intro|outro|recap, start, end}` in seconds → milliseconds. Zangetsu-style names
    /// (`op`, `ed`, `opening`, `ending`, `credits`) are accepted too.
    static func skip(from json: JSONValue) -> SkipSegment? {
        guard let start = json["start"]?.double, let end = json["end"]?.double, end > start else { return nil }
        let type: SkipType
        switch (json["type"]?.string ?? "").lowercased() {
        case "intro", "op", "opening": type = .op
        case "outro", "ed", "ending", "credits", "outro-credits": type = .ed
        case "recap": type = .recap
        case "mixed-op": type = .mixedOp
        case "mixed-ed": type = .mixedEd
        default: return nil
        }
        return SkipSegment(type: type, startMs: Int64(start * 1000), endMs: Int64(end * 1000))
    }
}
