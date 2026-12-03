import Foundation
import Libmpv
import MediaCore

/// One entry of mpv's `track-list`.
struct MPVTrack: Equatable {
    var id: Int
    var type: String
    var lang: String?
    var title: String?
    var codec: String?
    var external: Bool
    var selected: Bool

    /// Subtitles mpv draws itself: styled (ASS/SSA) and picture-based ones. Plain text goes to the overlay.
    var drawnByEngine: Bool {
        external || MPVTrack.engineCodecs.contains(codec ?? "")
    }

    static let engineCodecs: Set<String> = [
        "ass", "ssa", "hdmv_pgs_subtitle", "dvd_subtitle", "dvb_subtitle", "xsub", "dvb_teletext", "arib_caption",
    ]

    /// A name like AVPlayer's: the title, else the language, else "Track n".
    var displayName: String {
        let language = lang.map { MediaLanguage.displayName($0) }
        switch (title?.isEmpty == false ? title : nil, language) {
        case let (title?, language?) where !title.localizedCaseInsensitiveContains(language):
            return "\(language) · \(title)"
        case let (title?, _):
            return title
        case let (nil, language?):
            return language
        default:
            return "Track \(id)"
        }
    }

    var option: PlayerAudioOption {
        PlayerAudioOption(id: id, name: displayName, language: lang)
    }
}

/// Audio and subtitle tracks, external subtitle files and subtitle timing.
extension MPVEngine {
    func readTracks() {
        let count = Int(mpv.int("track-list/count") ?? 0)
        tracks = (0 ..< count).compactMap { index in
            let prefix = "track-list/\(index)/"
            guard let type = mpv.string(prefix + "type"), let id = mpv.int(prefix + "id") else { return nil }
            let lang = mpv.string(prefix + "lang")
            return MPVTrack(
                id: Int(id),
                type: type,
                lang: lang == "und" ? nil : lang,
                title: mpv.string(prefix + "title"),
                codec: mpv.string(prefix + "codec"),
                external: mpv.flag(prefix + "external") ?? false,
                selected: mpv.flag(prefix + "selected") ?? false
            )
        }
    }

    var audioOptions: [PlayerAudioOption] {
        tracks.filter { $0.type == "audio" }.map(\.option)
    }

    var selectedAudioID: Int? {
        tracks.first { $0.type == "audio" && $0.selected }?.id
    }

    func selectAudio(_ id: Int) {
        mpv.set("aid", String(id))
        readTracks()
        onEvent?(.tracksChanged)
    }

    /// The item's own subtitle tracks; files added with `showExternalSubtitle` are the model's tracks already.
    var subtitleOptions: [PlayerAudioOption] {
        tracks.filter { $0.type == "sub" && !$0.external }.map(\.option)
    }

    func selectSubtitleOption(_ id: Int?) {
        guard let id, let track = tracks.first(where: { $0.type == "sub" && $0.id == id }) else {
            mpv.set("sid", "no")
            showOnEngine(false)
            return
        }
        mpv.set("sid", String(id))
        showOnEngine(track.drawnByEngine)
    }

    /// mpv draws ASS/SSA with libass; other external formats stay with the overlay and its style settings.
    func rendersExternalSubtitle(_ ref: SubtitleRef) -> Bool {
        PlaybackEngineRouter.isStyled(ref)
    }

    func showExternalSubtitle(file: URL, ref: SubtitleRef) {
        if let id = externalTracks[ref.url] {
            mpv.set("sid", String(id))
        } else {
            let status = mpv.command(["sub-add", file.path, "select", ref.label, ref.lang ?? ""])
            guard status >= 0 else {
                onEvent?(.failed("mpv could not load the subtitles: \(MPVHandle.message(status))"))
                return
            }
            if let id = mpv.int("sid") {
                externalTracks[ref.url] = Int(id)
            }
        }
        showOnEngine(true)
    }

    func setSubtitleTiming(delayMs: Int64, skew: Double) {
        subtitleDelayMs = delayMs
        subtitleSkew = skew
        applySubtitleTiming()
    }

    /// Engine-drawn subtitles show with the delay and speed; text for the overlay is taken untimed (the overlay
    /// applies them to its cues, like AVPlayer's).
    private func showOnEngine(_ drawn: Bool) {
        engineDrawsSubtitles = drawn
        mpv.set("sub-visibility", flag: drawn)
        applySubtitleTiming()
    }

    private func applySubtitleTiming() {
        mpv.set("sub-delay", double: engineDrawsSubtitles ? Double(subtitleDelayMs) / 1000 : 0)
        mpv.set("sub-speed", double: engineDrawsSubtitles ? subtitleSkew : 1)
    }
}
