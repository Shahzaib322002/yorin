import Foundation

/// A source as the "Watching from" chip, its menu, the player's source rows and the "Playing from" indicator show it:
/// its name, what kind it is and the icon it publishes (a CloudStream repository's `iconUrl`, an extension's icon,
/// a Stremio add-on's manifest `logo`).
public struct WatchSourceInfo: Sendable, Hashable {
    public var name: String
    public var kind: WatchSourceKind?
    /// The icon's address, already chosen from the candidates (`WatchSourceInfo.icon(from:)`); nil shows the kind's
    /// symbol.
    public var iconURL: String?

    public init(name: String, kind: WatchSourceKind?, iconURL: String? = nil) {
        self.name = name
        self.kind = kind
        self.iconURL = iconURL
    }

    /// The first usable icon address of `candidates` (best first): trimmed, http(s) or a file, never empty.
    public static func icon(from candidates: [String?]) -> String? {
        for candidate in candidates {
            guard let text = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
                  let url = URL(string: text), let scheme = url.scheme?.lowercased(),
                  ["http", "https", "file"].contains(scheme) else { continue }
            if scheme != "file", url.host?.isEmpty ?? true {
                continue
            }
            return text
        }
        return nil
    }

    /// The icon addresses worth warming for a set of sources or choices: usable ones only, each once, in order, so
    /// menus and sheets draw them from the cache the moment they open.
    public static func prefetchURLs(_ candidates: [String?]) -> [String] {
        var seen = Set<String>()
        return candidates.compactMap { icon(from: [$0]) }.filter { seen.insert($0).inserted }
    }

    /// The source a stream's label belongs to (`StreamProvider.name`, compared without case), among `sources`.
    public static func match(provider: String?, in sources: [WatchSourceInfo]) -> WatchSourceInfo? {
        guard let provider = StreamProvider.name(provider)?.lowercased() else { return nil }
        return sources.first { $0.name.lowercased() == provider }
    }

    /// The name shown with the kind: "AnimeUnity · CloudStream".
    public var playingLabel: String {
        kind.map { "\(name) · \($0.label)" } ?? name
    }

    /// "Playing from AnimeUnity, CloudStream" (the label VoiceOver reads).
    public var playingSpoken: String {
        "Playing from \(WatchSourceKind.spoken(name: name, kind: kind))"
    }

    /// What the indicator shows for a stream's provider: the known source, or just the provider's name.
    public static func playing(provider: String?, in sources: [WatchSourceInfo]) -> WatchSourceInfo? {
        if let known = match(provider: provider, in: sources) {
            return known
        }
        return StreamProvider.name(provider).map { WatchSourceInfo(name: $0, kind: nil) }
    }
}

public extension WatchSourceKind {
    /// The generic symbol shown when a source has no icon or it fails to load.
    var symbolName: String {
        switch self {
        case .aniyomi: "play.rectangle.fill"
        case .cloudStream: "cloud.fill"
        case .stremio: "puzzlepiece.extension.fill"
        case .extensionSource: "shippingbox.fill"
        }
    }

    /// The symbol for a source with no known kind.
    static let genericSymbolName = "play.circle.fill"
}
