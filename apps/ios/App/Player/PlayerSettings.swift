import Foundation
import MediaCore
import Observation

/// What happens with a saved position when an episode opens.
enum ResumeBehavior: Int, CaseIterable, Identifiable {
    /// Jump there, with a "Start over" pill for a few seconds.
    case automatic = 0
    /// Always start from the beginning.
    case never = 1

    var id: Int {
        rawValue
    }

    var title: String {
        switch self {
        case .automatic: "Resume where you left off"
        case .never: "Always start over"
        }
    }
}

/// How the video fills the screen. Pinch zoom works on top of it.
enum VideoFit: Int, CaseIterable, Identifiable {
    case fit = 0
    case fill = 1
    case stretch = 2

    var id: Int {
        rawValue
    }

    var title: String {
        switch self {
        case .fit: "Fit"
        case .fill: "Fill"
        case .stretch: "Stretch"
        }
    }

    var systemImage: String {
        switch self {
        case .fit: "rectangle.arrowtriangle.2.inward"
        case .fill: "rectangle.arrowtriangle.2.outward"
        case .stretch: "arrow.left.and.right.square"
        }
    }

    var next: VideoFit {
        VideoFit(rawValue: (rawValue + 1) % Self.allCases.count) ?? .fit
    }
}

/// The player's settings (Settings → Watching and the in-player panel), in UserDefaults as `ReaderSettings`.
@MainActor
@Observable
final class PlayerSettings {
    static let shared = PlayerSettings()

    @ObservationIgnored let defaults: UserDefaults

    /// Seconds per double tap on the sides (5, 10, 15, 30).
    var doubleTapStep: Int {
        didSet { defaults.set(doubleTapStep, forKey: Keys.doubleTapStep) }
    }

    static let doubleTapSteps = [5, 10, 15, 30]

    var autoplay: Bool {
        didSet { defaults.set(autoplay, forKey: Keys.autoplay) }
    }

    var skipFillerOnAutoplay: Bool {
        didSet { defaults.set(skipFillerOnAutoplay, forKey: Keys.skipFiller) }
    }

    var skipIntro: SkipMode {
        didSet { defaults.set(skipIntro.rawValue, forKey: Keys.skipIntro) }
    }

    var skipOutro: SkipMode {
        didSet { defaults.set(skipOutro.rawValue, forKey: Keys.skipOutro) }
    }

    var skipRecap: SkipMode {
        didSet { defaults.set(skipRecap.rawValue, forKey: Keys.skipRecap) }
    }

    /// The batch 1 auto-skip switches; Off and Button both read false.
    var autoSkipOpening: Bool {
        get { skipIntro == .auto }
        set { skipIntro = newValue ? .auto : .button }
    }

    var autoSkipEnding: Bool {
        get { skipOutro == .auto }
        set { skipOutro = newValue ? .auto : .button }
    }

    var autoSkipRecap: Bool {
        get { skipRecap == .auto }
        set { skipRecap = newValue ? .auto : .button }
    }

    func skipMode(for type: SkipType) -> SkipMode {
        switch type {
        case .op, .mixedOp: skipIntro
        case .ed, .mixedEd: skipOutro
        case .recap: skipRecap
        }
    }

    var resume: ResumeBehavior {
        didSet { defaults.set(resume.rawValue, forKey: Keys.resume) }
    }

    /// "When I press Play": continue with the last source (the default), always open Where to watch, or start the best
    /// stream. Migration in `PlayPressBehavior`.
    var playPress: PlayPressBehavior {
        didSet { defaults.set(playPress.rawValue, forKey: Keys.playPress) }
    }

    /// Preferred height (720, 1080 …) on Wi-Fi, nil for Auto.
    var defaultQuality: Int? {
        didSet { defaults.set(defaultQuality ?? 0, forKey: Keys.defaultQuality) }
    }

    /// Preferred height on cellular, nil for Auto.
    var defaultQualityCellular: Int? {
        didSet { defaults.set(defaultQualityCellular ?? 0, forKey: Keys.defaultQualityCellular) }
    }

    static let qualityChoices: [Int?] = [nil, 1080, 720, 480, 360]

    func defaultQuality(cellular: Bool) -> Int? {
        cellular ? defaultQualityCellular : defaultQuality
    }

    var cellularPolicy: CellularPolicy {
        didSet { defaults.set(cellularPolicy.rawValue, forKey: Keys.cellularPolicy) }
    }

    /// Picture in Picture starts on its own when the app goes to the background during playback.
    var autoPiP: Bool {
        didSet { defaults.set(autoPiP, forKey: Keys.autoPiP) }
    }

    /// The right-side swipe can take the volume above 100% (up to 200%) where the stream allows it.
    var volumeBoost: Bool {
        didSet { defaults.set(volumeBoost, forKey: Keys.volumeBoost) }
    }

    /// Sub or dub first, nil for whatever the source lists first.
    var preferredKind: StreamKind? {
        didSet { defaults.set(preferredKind?.rawValue, forKey: Keys.preferredKind) }
    }

    var audioPreference: AudioPreference {
        get { AudioPreference(kind: preferredKind) }
        set { preferredKind = newValue.kind }
    }

    /// Subtitle languages in order of preference (ISO codes); the first one a title has is picked.
    var subtitleLanguages: [String] {
        didSet { defaults.set(subtitleLanguages, forKey: Keys.subtitleLanguages) }
    }

    /// The viewer saved a list (the default only filters online results; `docs/subtitle-languages.md`).
    var subtitleLanguagesChosen: Bool {
        defaults.object(forKey: Keys.subtitleLanguages) != nil
    }

    /// Looks on OpenSubtitles when the source has no subtitles in a preferred language (needs an IMDb id).
    var onlineSubtitlesAuto: Bool {
        didSet { defaults.set(onlineSubtitlesAuto, forKey: Keys.onlineSubtitlesAuto) }
    }

    /// Subtitle text size in points at a phone's landscape width.
    var subtitleSize: Double {
        didSet { defaults.set(subtitleSize, forKey: Keys.subtitleSize) }
    }

    var subtitleWeight: SubtitleWeight {
        didSet { defaults.set(subtitleWeight.rawValue, forKey: Keys.subtitleWeight) }
    }

    var subtitleColor: SubtitleColor {
        didSet { defaults.set(subtitleColor.rawValue, forKey: Keys.subtitleColor) }
    }

    var subtitleBackgroundOpacity: Double {
        didSet { defaults.set(subtitleBackgroundOpacity, forKey: Keys.subtitleBackgroundOpacity) }
    }

    var subtitleEdge: SubtitleEdge {
        didSet { defaults.set(subtitleEdge.rawValue, forKey: Keys.subtitleEdge) }
    }

    /// 0 … 0.4 of the height between the bottom lines and the bottom edge.
    var subtitlePosition: Double {
        didSet { defaults.set(subtitlePosition, forKey: Keys.subtitlePosition) }
    }

    var subtitleStyle: SubtitleStyle {
        SubtitleStyle(
            size: subtitleSize,
            weight: subtitleWeight,
            color: subtitleColor,
            backgroundOpacity: subtitleBackgroundOpacity,
            edge: subtitleEdge,
            verticalOffset: subtitlePosition
        )
    }

    func resetSubtitleStyle() {
        let style = SubtitleStyle()
        subtitleSize = style.size
        subtitleWeight = style.weight
        subtitleColor = style.color
        subtitleBackgroundOpacity = style.backgroundOpacity
        subtitleEdge = style.edge
        subtitlePosition = style.verticalOffset
    }

    /// Watched at this fraction of the runtime (0.75, 0.85, 0.9).
    var watchedThreshold: Double {
        didSet { defaults.set(watchedThreshold, forKey: Keys.watchedThreshold) }
    }

    static let watchedThresholds = [0.75, 0.85, 0.9]

    var fit: VideoFit {
        didSet { defaults.set(fit.rawValue, forKey: Keys.fit) }
    }

    /// AVPlayer, mpv, or each where it plays best (Automatic).
    var engine: PlayerEnginePreference {
        didSet { defaults.set(engine.rawValue, forKey: PlayerEnginePreference.key) }
    }

    /// The segments set to skip on their own.
    var skipToggles: SkipToggles {
        SkipToggles(op: skipIntro == .auto, ed: skipOutro == .auto, recap: skipRecap == .auto)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let step = defaults.integer(forKey: Keys.doubleTapStep)
        doubleTapStep = Self.doubleTapSteps.contains(step) ? step : 10
        autoplay = defaults.object(forKey: Keys.autoplay) as? Bool ?? true
        skipFillerOnAutoplay = defaults.bool(forKey: Keys.skipFiller)
        skipIntro = Self.skipMode(defaults, Keys.skipIntro, legacy: Keys.autoSkipOpening)
        skipOutro = Self.skipMode(defaults, Keys.skipOutro, legacy: Keys.autoSkipEnding)
        skipRecap = Self.skipMode(defaults, Keys.skipRecap, legacy: Keys.autoSkipRecap)
        resume = ResumeBehavior(rawValue: defaults.integer(forKey: Keys.resume)) ?? .automatic
        playPress = PlayPressBehavior(stored: defaults.object(forKey: Keys.playPress) as? Int)
        let quality = defaults.integer(forKey: Keys.defaultQuality)
        defaultQuality = quality > 0 ? quality : nil
        let cellularQuality = defaults.integer(forKey: Keys.defaultQualityCellular)
        defaultQualityCellular = cellularQuality > 0 ? cellularQuality : nil
        cellularPolicy = CellularPolicy(rawValue: defaults.integer(forKey: Keys.cellularPolicy)) ?? .ask
        autoPiP = defaults.object(forKey: Keys.autoPiP) as? Bool ?? true
        volumeBoost = defaults.object(forKey: Keys.volumeBoost) as? Bool ?? true
        preferredKind = defaults.string(forKey: Keys.preferredKind).flatMap(StreamKind.init(rawValue:))
        // First run: the device's languages, then English.
        subtitleLanguages = defaults.stringArray(forKey: Keys.subtitleLanguages)
            ?? SubtitleLanguages.defaults(preferred: Locale.preferredLanguages)
        onlineSubtitlesAuto = defaults.object(forKey: Keys.onlineSubtitlesAuto) as? Bool ?? true
        let style = SubtitleStyle()
        let size = defaults.double(forKey: Keys.subtitleSize)
        subtitleSize = size > 0 ? size : style.size
        subtitleWeight = (defaults.object(forKey: Keys.subtitleWeight) as? Int).flatMap(SubtitleWeight.init(rawValue:))
            ?? style.weight
        subtitleColor = SubtitleColor(rawValue: defaults.integer(forKey: Keys.subtitleColor)) ?? style.color
        // Batch 1 stored one "background" choice: outline (0), drop shadow (1) or box (2).
        let legacy = defaults.object(forKey: Keys.subtitleBackground) as? Int
        subtitleBackgroundOpacity = defaults.object(forKey: Keys.subtitleBackgroundOpacity) as? Double
            ?? (legacy == 2 ? 0.65 : style.backgroundOpacity)
        subtitleEdge = (defaults.object(forKey: Keys.subtitleEdge) as? Int).flatMap(SubtitleEdge.init(rawValue:))
            ?? (legacy == 1 ? .shadow : legacy == 2 ? SubtitleEdge.none : style.edge)
        subtitlePosition = defaults.object(forKey: Keys.subtitlePosition) as? Double ?? style.verticalOffset
        let threshold = defaults.double(forKey: Keys.watchedThreshold)
        watchedThreshold = threshold > 0 ? threshold : WatchProgressPolicy.defaultWatchedThreshold
        fit = VideoFit(rawValue: defaults.integer(forKey: Keys.fit)) ?? .fit
        engine = PlayerEnginePreference(rawValue: defaults.integer(forKey: PlayerEnginePreference.key)) ?? .automatic
    }

    /// The stored mode, else the batch 1 auto-skip switch (on = Auto, off = Button).
    private static func skipMode(_ defaults: UserDefaults, _ key: String, legacy: String) -> SkipMode {
        if let raw = defaults.object(forKey: key) as? Int, let mode = SkipMode(rawValue: raw) {
            return mode
        }
        return defaults.bool(forKey: legacy) ? .auto : .button
    }

    enum Keys {
        static let doubleTapStep = "player_double_tap_step"
        static let autoplay = "player_autoplay"
        static let skipFiller = "player_skip_filler"
        static let autoSkipOpening = "player_auto_skip_op"
        static let autoSkipEnding = "player_auto_skip_ed"
        static let autoSkipRecap = "player_auto_skip_recap"
        static let skipIntro = "player_skip_intro_mode"
        static let skipOutro = "player_skip_outro_mode"
        static let skipRecap = "player_skip_recap_mode"
        static let resume = "player_resume"
        static let playPress = "player_play_press"
        static let defaultQuality = "player_default_quality"
        static let defaultQualityCellular = "player_default_quality_cellular"
        static let cellularPolicy = "player_cellular_policy"
        static let autoPiP = "player_auto_pip"
        static let volumeBoost = "player_volume_boost"
        static let preferredKind = "player_preferred_kind"
        static let subtitleLanguages = "player_subtitle_languages"
        static let onlineSubtitlesAuto = "player_online_subtitles_auto"
        static let subtitleSize = "player_subtitle_size"
        static let subtitleBackground = "player_subtitle_background"
        static let subtitleWeight = "player_subtitle_weight"
        static let subtitleColor = "player_subtitle_color"
        static let subtitleBackgroundOpacity = "player_subtitle_background_opacity"
        static let subtitleEdge = "player_subtitle_edge"
        static let subtitlePosition = "player_subtitle_position"
        static let watchedThreshold = "player_watched_threshold"
        static let fit = "player_fit"
    }
}
