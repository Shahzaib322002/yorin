import Foundation
import MediaCore

/// The player choices Settings › Playback sets on the TV. They are stored under the keys iOS uses
/// (`PlayerSettings.Keys`, `PlayerEnginePreference.key`), so the shared ranker and engine router read them as they
/// do there.
enum TVPlayerSettings {
    static let qualityKey = "player_default_quality"
    static let kindKey = "player_preferred_kind"
    static let subtitleLanguagesKey = "player_subtitle_languages"
    static let audioLanguageKey = "tv_audio_language"
    static let autoplayKey = "tv_autoplay_next"

    private static var defaults: UserDefaults {
        .standard
    }

    // MARK: Engine

    static var engine: PlayerEnginePreference {
        get { PlayerEnginePreference.current }
        set { defaults.set(newValue.rawValue, forKey: PlayerEnginePreference.key) }
    }

    // MARK: Quality

    /// Preferred height in pixels, nil for the best there is.
    static let qualityChoices: [Int?] = [nil, 2160, 1080, 720, 480]

    static var quality: Int? {
        get {
            let value = defaults.integer(forKey: qualityKey)
            return value > 0 ? value : nil
        }
        set { defaults.set(newValue ?? 0, forKey: qualityKey) }
    }

    static func qualityTitle(_ value: Int?) -> String {
        guard let value else { return "Best available" }
        return value >= 2160 ? "4K" : "\(value)p"
    }

    // MARK: Audio and subtitles

    /// Sub or dub first, nil for whatever the source lists first.
    static var kind: StreamKind? {
        get { defaults.string(forKey: kindKey).flatMap(StreamKind.init(rawValue:)) }
        set { defaults.set(newValue?.rawValue, forKey: kindKey) }
    }

    static let languages: [(code: String, name: String)] = [
        ("en", "English"), ("ja", "Japanese"), ("es", "Spanish"), ("fr", "French"), ("de", "German"),
        ("it", "Italian"), ("pt", "Portuguese"), ("ru", "Russian"), ("ko", "Korean"), ("zh", "Chinese"),
    ]

    static func languageName(_ code: String?) -> String {
        guard let code else { return "Automatic" }
        return languages.first { $0.code == code }?.name ?? code
    }

    /// The audio language to prefer, nil for the stream's own order.
    static var audioLanguage: String? {
        get { defaults.string(forKey: audioLanguageKey) }
        set { defaults.set(newValue, forKey: audioLanguageKey) }
    }

    /// Subtitle language (ISO code), "off" for none. The first of iOS's list is used when it is set.
    static var subtitleLanguage: String {
        get { (defaults.stringArray(forKey: subtitleLanguagesKey) ?? ["en"]).first ?? "en" }
        set { defaults.set(newValue == "off" ? [] : [newValue], forKey: subtitleLanguagesKey) }
    }

    static var subtitlesOff: Bool {
        (defaults.stringArray(forKey: subtitleLanguagesKey) ?? ["en"]).isEmpty
    }

    static func subtitleTitle() -> String {
        subtitlesOff ? "Off" : languageName(subtitleLanguage)
    }

    // MARK: Next episode

    static var autoplayNext: Bool {
        get { defaults.object(forKey: autoplayKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: autoplayKey) }
    }
}
