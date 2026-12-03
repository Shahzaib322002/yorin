import MangaData
import Observation
import SwiftUI

/// The app-wide mode picked from the chip in Library, Recents, Browse and Search. Anime and Movies & TV are
/// separate modes and never share a screen.
enum MediaMode: String, CaseIterable, Identifiable, Hashable, Sendable {
    case manga
    case anime
    case moviesTV

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .manga: "Manga"
        case .anime: "Anime"
        case .moviesTV: "Movies & TV"
        }
    }

    var systemImage: String {
        switch self {
        case .manga: "book.fill"
        case .anime: "play.rectangle.fill"
        case .moviesTV: "film.fill"
        }
    }

    /// The Library tab's icon while this mode is on.
    var libraryTabImage: String {
        switch self {
        case .manga: "books.vertical.fill"
        case .anime: "play.rectangle.on.rectangle.fill"
        case .moviesTV: "film.stack.fill"
        }
    }

    var tint: Color {
        switch self {
        case .manga: .accentColor
        case .anime: .pink
        case .moviesTV: .purple
        }
    }

    /// The `media.kind`s this mode shows; empty for manga.
    var kinds: Set<MediaKind> {
        switch self {
        case .manga: []
        case .anime: [.anime]
        case .moviesTV: [.tv, .movie]
        }
    }

    var isMedia: Bool {
        self != .manga
    }

    /// ⌃⌘1, ⌃⌘2, ⌃⌘3.
    var shortcut: KeyEquivalent {
        switch self {
        case .manga: "1"
        case .anime: "2"
        case .moviesTV: "3"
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

    /// The mode picked last; read `mode` for the one in effect.
    private(set) var storedMode: MediaMode
    /// Modes left out of the chip ("Manage modes…"). Manga can't be hidden.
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
        storedMode = defaults.string(forKey: Self.modeKey).flatMap(MediaMode.init(rawValue:)) ?? .manga
        hiddenModes = Set((defaults.stringArray(forKey: Self.hiddenModesKey) ?? []).compactMap(MediaMode.init))
            .subtracting([.manga])
    }

    /// The mode in effect: Manga whenever the feature is off or the stored mode is hidden.
    var mode: MediaMode {
        guard featureEnabled, !hiddenModes.contains(storedMode) else { return .manga }
        return storedMode
    }

    /// The modes the chip offers.
    var visibleModes: [MediaMode] {
        MediaMode.allCases.filter { !hiddenModes.contains($0) }
    }

    /// Switches mode; false (and nothing changes) when the feature is off or the mode is hidden.
    @discardableResult
    func select(_ mode: MediaMode) -> Bool {
        guard featureEnabled || mode == .manga, !hiddenModes.contains(mode), mode != self.mode else { return false }
        storedMode = mode
        defaults.set(mode.rawValue, forKey: Self.modeKey)
        return true
    }

    func setHidden(_ mode: MediaMode, _ hidden: Bool) {
        guard mode != .manga else { return }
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
