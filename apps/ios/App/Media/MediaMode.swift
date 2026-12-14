import MangaData
import Observation
import SwiftUI

/// The app-wide mode picked from the chip in Library, Recents, Browse and Search. Anime and Movies & TV are
/// separate modes and never share a screen.
enum MediaMode: String, CaseIterable, Identifiable, Hashable, Sendable {
    case manga
    case anime
    case moviesTV
    case novels

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .manga: "Manga"
        case .anime: "Anime"
        case .moviesTV: "Movies & TV"
        case .novels: "Books"
        }
    }

    var systemImage: String {
        switch self {
        case .manga: "book.fill"
        case .anime: "play.rectangle.fill"
        case .moviesTV: "film.fill"
        case .novels: "book.closed.fill"
        }
    }

    /// The Library tab's icon while this mode is on.
    var libraryTabImage: String {
        switch self {
        case .manga: "books.vertical.fill"
        case .anime: "play.rectangle.on.rectangle.fill"
        case .moviesTV: "film.stack.fill"
        case .novels: "books.vertical"
        }
    }

    /// The tint as text or an icon on the app background: Novels' gold is darkened on light backgrounds.
    var textTint: Color {
        self == .novels ? .novelsAccentText : tint
    }

    var tint: Color {
        switch self {
        case .manga: .accentColor
        case .anime: .pink
        case .moviesTV: .purple
        case .novels: .novelsAccent
        }
    }

    /// The `media.kind`s this mode shows; empty for manga.
    var kinds: Set<MediaKind> {
        switch self {
        case .manga: []
        case .anime: [.anime]
        case .moviesTV: [.tv, .movie]
        case .novels: []
        }
    }

    /// Anime and Movies & TV (the `media` table). Novels have their own tables and screens.
    var isMedia: Bool {
        self == .anime || self == .moviesTV
    }

    var isNovels: Bool {
        self == .novels
    }

    /// ⌃⌘1 … ⌃⌘4.
    var shortcut: KeyEquivalent {
        switch self {
        case .manga: "1"
        case .anime: "2"
        case .moviesTV: "3"
        case .novels: "4"
        }
    }
}

/// The feature switch and the current mode, remembered across launches. While the switch is off the effective mode
/// is always Manga, so the manga app is unchanged.
@MainActor
@Observable
final class MediaModeStore {
    static let shared = MediaModeStore()
    static let enabledKey = "media_enabled"
    static let novelsEnabledKey = "novels_enabled"
    static let modeKey = "media_mode"
    static let hiddenModesKey = "media_hidden_modes"

    /// `FeatureSwitch.media`: "Anime, Movies & TV".
    var featureEnabled: Bool {
        didSet {
            defaults.set(featureEnabled, forKey: Self.enabledKey)
            if !featureEnabled {
                library = [:]
            }
        }
    }

    /// `FeatureSwitch.novels`: Novels as a fourth mode. Off until the user turns it on.
    var novelsEnabled: Bool {
        didSet { defaults.set(novelsEnabled, forKey: Self.novelsEnabledKey) }
    }

    /// The mode picked last; read `mode` for the one in effect.
    private(set) var storedMode: MediaMode
    /// Modes turned off in Settings › Modes. Any mode can be hidden, but one always stays on.
    var hiddenModes: Set<MediaMode> {
        didSet { defaults.set(hiddenModes.map(\.rawValue).sorted(), forKey: Self.hiddenModesKey) }
    }

    /// Library counts for the chip's menu.
    var library: [MediaMode: Int] = [:]
    /// Bumped after a change to the media library, so open screens reload.
    var libraryVersion = 0

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // On by default: only an explicit "off" from the user keeps it off (a friend couldn't find the switch).
        featureEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        novelsEnabled = defaults.object(forKey: Self.novelsEnabledKey) as? Bool ?? false
        storedMode = defaults.string(forKey: Self.modeKey).flatMap(MediaMode.init(rawValue:)) ?? .manga
        hiddenModes = Set((defaults.stringArray(forKey: Self.hiddenModesKey) ?? []).compactMap(MediaMode.init))
        // Leftovers of the old "Show in the chip" list: the four switches show exactly what is visible.
        let flags = modeFlags
        let fixed = flags.normalized
        if fixed != flags {
            apply(fixed)
        }
    }

    /// Whether the switch that owns `mode` is on (Manga always is).
    func isAvailable(_ mode: MediaMode) -> Bool {
        switch mode {
        case .manga: true
        case .novels: novelsEnabled
        case .anime, .moviesTV: featureEnabled
        }
    }

    /// Whether the chip and the sidebar segment show: more than one mode is on.
    var chipEnabled: Bool {
        visibleModes.count > 1
    }

    /// The mode in effect: the stored one while it is on, else Manga, else the first mode that is on.
    var mode: MediaMode {
        if isAvailable(storedMode), !hiddenModes.contains(storedMode) {
            return storedMode
        }
        return visibleModes.first ?? .manga
    }

    /// The modes the chip offers.
    var visibleModes: [MediaMode] {
        modeFlags.onModes
    }

    /// Switches mode; false (and nothing changes) when the feature is off or the mode is hidden.
    @discardableResult
    func select(_ mode: MediaMode) -> Bool {
        guard isAvailable(mode), !hiddenModes.contains(mode), mode != self.mode else { return false }
        storedMode = mode
        defaults.set(mode.rawValue, forKey: Self.modeKey)
        return true
    }

    /// The four switches of Settings › Modes, read from the stored flags.
    var modeFlags: ModeFlags {
        ModeFlags(media: featureEnabled, novels: novelsEnabled, hidden: hiddenModes)
    }

    /// Turns `mode` on or off through `ModeFlags`; false when it is the last one on.
    @discardableResult
    func setOn(_ mode: MediaMode, _ on: Bool) -> Bool {
        guard let next = modeFlags.setting(mode, on: on) else { return false }
        apply(next)
        return true
    }

    /// The "Anime, Movies & TV" feature switch: both modes on or both off; false when that would leave none on.
    @discardableResult
    func setMediaOn(_ on: Bool) -> Bool {
        guard let next = modeFlags.settingMedia(on: on) else { return false }
        apply(next)
        return true
    }

    private func apply(_ next: ModeFlags) {
        if next.media != featureEnabled {
            featureEnabled = next.media
        }
        if next.novels != novelsEnabled {
            novelsEnabled = next.novels
        }
        if next.hidden != hiddenModes {
            hiddenModes = next.hidden
        }
    }

    func setHidden(_ mode: MediaMode, _ hidden: Bool) {
        if hidden {
            hiddenModes.insert(mode)
        } else {
            hiddenModes.remove(mode)
        }
    }

    func libraryChanged() {
        libraryVersion += 1
    }

    /// "12 in library", or nil before the count is known.
    func countLabel(_ mode: MediaMode) -> String? {
        library[mode].map { "\($0) in library" }
    }
}

/// One navigation stack per (tab, mode), so switching modes and back keeps where each tab was.
struct ModePathStore {
    private var stacks: [String: NavigationPath] = [:]

    private static func key(_ tab: RootView.Tab, _ mode: MediaMode) -> String {
        "\(tab.rawValue)-\(mode.rawValue)"
    }

    /// Saves the outgoing mode's stacks and returns the incoming mode's.
    mutating func swap(
        _ paths: [RootView.Tab: NavigationPath],
        from old: MediaMode,
        to new: MediaMode
    ) -> [RootView.Tab: NavigationPath] {
        var next: [RootView.Tab: NavigationPath] = [:]
        for tab in RootView.Tab.allCases {
            if let path = paths[tab] {
                stacks[Self.key(tab, old)] = path
            }
            // Settings has no modes: its stack stays.
            next[tab] = tab == .settings ? paths[tab] : stacks[Self.key(tab, new)]
        }
        return next.compactMapValues { $0 }
    }
}
