import Foundation

/// Settings → Watching → "When I press Play".
///
/// Stored as an Int under `player_play_press`, written only when the viewer picks a value (nothing else writes the
/// key). Migration to Continue with last source as the default: a missing value (never touched) reads as the new
/// default, 1 stays Play the best stream, and 0, which only an explicit pick of the old "Ask where to watch" wrote,
/// stays Always ask.
public enum PlayPressBehavior: Int, CaseIterable, Identifiable, Sendable {
    /// Play starts the episode from the source this title last played on; Where to watch when there is none, when it
    /// doesn't have the episode or when it fails to start.
    case lastSource = 2
    /// Play opens Where to watch (Play best match and Continue with … at its top).
    case ask = 0
    /// Play starts the best stream at once.
    case best = 1

    /// A missing setting reads as Continue with last source.
    public static let `default`: PlayPressBehavior = .lastSource

    public var id: Int {
        rawValue
    }

    public var title: String {
        switch self {
        case .lastSource: "Continue with last source"
        case .ask: "Always ask"
        case .best: "Play the best stream"
        }
    }

    public var detail: String {
        switch self {
        case .lastSource: "Plays from the source you last watched this title on; asks when there is none"
        case .ask: "Opens Where to watch every time"
        case .best: "Starts the best stream from your sources and add-ons"
        }
    }

    /// The stored value; a missing or unknown value falls back to the default.
    public init(stored: Int?) {
        self = stored.flatMap(PlayPressBehavior.init(rawValue:)) ?? .default
    }
}

/// What pressing Play (on a title page, a Continue watching card or Recents) does.
public enum PlayPressAction: Equatable, Sendable {
    /// Open Where to watch, with an optional short note on top ("Seeder doesn't have this episode").
    case ask(note: String?)
    /// Start the episode from this source (its best stream), without a sheet.
    case playFrom(String)
    /// Start the best stream from every source.
    case playBest
}

public enum PlayPress {
    /// The first decision, before any streams are known. `secondary` is the long press (Choose source): always
    /// Where to watch.
    public static func decide(
        _ behavior: PlayPressBehavior,
        remembered: String?,
        secondary: Bool = false
    ) -> PlayPressAction {
        if secondary { return .ask(note: nil) }
        switch behavior {
        case .ask: return .ask(note: nil)
        case .best: return .playBest
        case .lastSource:
            guard let remembered, !remembered.isEmpty else { return .ask(note: nil) }
            return .playFrom(remembered)
        }
    }

    public enum Resolution: Equatable, Sendable {
        /// The source's own streams, in the order given (best first).
        case play([MediaStream])
        case ask(note: String)
    }

    /// The remembered source's streams for the episode play when there are any; otherwise Where to watch opens with
    /// a note. Never another source's streams. Its P2P torrents ("Seeder · P2P") are its streams too.
    public static func resolve(_ streams: [MediaStream], source: String) -> Resolution {
        let own = streams.filter { StreamProvider.matches($0.label, provider: source) }
        return own.isEmpty ? .ask(note: missingNote(source)) : .play(own)
    }

    public static func missingNote(_ source: String) -> String {
        "\(source) doesn't have this episode"
    }

    public static func failedNote(_ source: String) -> String {
        "\(source) couldn't play it"
    }

    /// The source a title last played on: the stream label the player remembered when playback started, else the
    /// add-on picked for it in Where to watch.
    public static func rememberedSource(played: String?, picked: String?) -> String? {
        [played, picked].compactMap { $0 }.first { !$0.isEmpty }
    }
}

/// Plugin streams (Nuvio, SkyStream) are never the automatic first pick while an add-on, source or server has a
/// stream: they rank after them for autoplay and for Best match, in both Play modes. They stay selectable.
public enum PluginStreamOrder {
    /// The streams with the plugins' after everyone else's, each part in its own order.
    public static func pluginsLast(_ streams: [MediaStream], plugins: Set<String>) -> [MediaStream] {
        guard !plugins.isEmpty else { return streams }
        let isPlugin = { (stream: MediaStream) in stream.label.map(plugins.contains) ?? false }
        return streams.filter { !isPlugin($0) } + streams.filter(isPlugin)
    }

    /// The same for anything with a provider name (the picker's rows).
    public static func pluginsLast<Item>(_ items: [Item], plugins: Set<String>, name: (Item) -> String?) -> [Item] {
        guard !plugins.isEmpty else { return items }
        var others: [Item] = []
        var last: [Item] = []
        for item in items {
            if let label = name(item), plugins.contains(label) {
                last.append(item)
            } else {
                others.append(item)
            }
        }
        return others + last
    }

    /// Whether Play keeps waiting before starting: only plugin streams are there so far while an add-on (or
    /// source, server) is still searching.
    public static func waitsForOthers(playable: [MediaStream], plugins: Set<String>, othersSearching: Bool) -> Bool {
        guard othersSearching else { return false }
        return !playable.contains { stream in !(stream.label.map(plugins.contains) ?? false) }
    }
}
