import MediaCore
import SwiftUI

/// A source's real icon (a CloudStream repository's icon, an extension's icon, a Stremio add-on's logo) at `size`,
/// loaded through the cover loader (cached in memory and on disk); the kind's generic symbol while it loads, when the
/// source has none and when it fails.
struct WatchSourceIcon: View {
    let kind: WatchSourceKind?
    var iconURL: String?
    var size: CGFloat = 20
    var onDark = false

    @State private var image: UIImage?

    init(kind: WatchSourceKind?, iconURL: String? = nil, size: CGFloat = 20, onDark: Bool = false) {
        self.kind = kind
        self.iconURL = iconURL
        self.size = size
        self.onDark = onDark
        _image = State(initialValue: WatchSourceIconCache.cached(iconURL))
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: kind?.symbolName ?? WatchSourceKind.genericSymbolName)
                    .font(.system(size: size * 0.55, weight: .semibold))
                    .foregroundStyle(onDark ? Color.white.opacity(0.85) : Color.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.primary.opacity(onDark ? 0 : 0.08))
                    .background(onDark ? Color.white.opacity(0.14) : .clear)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
        .accessibilityHidden(true)
        .task(id: iconURL) {
            if image == nil || WatchSourceIconCache.cached(iconURL) == nil {
                image = await WatchSourceIconCache.load(iconURL)
            }
        }
    }
}

/// Loads source icons through the app's image loader, and keeps small rounded copies for places that only take a
/// plain image (menu items).
@MainActor
enum WatchSourceIconCache {
    private static var ready: [String: UIImage] = [:]
    private static var rounded: [String: UIImage] = [:]

    /// The icon if it was loaded before, so views draw it on their first frame.
    static func cached(_ url: String?) -> UIImage? {
        url.flatMap { ready[$0] }
    }

    /// The small rounded copy for menu items (they take plain images and snapshot when opened), if loaded.
    static func menuImage(_ url: String?) -> UIImage? {
        url.flatMap { rounded[$0] }
    }

    static func load(_ url: String?) async -> UIImage? {
        guard let url, !url.isEmpty else { return nil }
        if let known = ready[url] {
            return known
        }
        let loaded: UIImage?
        if let cached = await ImageLoader.shared.cachedImage(for: url) {
            loaded = cached
        } else {
            loaded = try? await ImageLoader.shared.image(for: url, referer: nil)
        }
        if let loaded {
            ready[url] = loaded
            rounded[url] = menuIcon(loaded)
        }
        return loaded
    }

    /// Warms every usable icon (`WatchSourceInfo.prefetchURLs`) so menus, sheets and the player draw them at once.
    static func prefetch(_ candidates: [String?]) async {
        for url in WatchSourceInfo.prefetchURLs(candidates) where ready[url] == nil {
            _ = await load(url)
        }
    }

    /// `image` at `side` points with rounded corners, as a menu item's icon.
    static func menuIcon(_ image: UIImage, side: CGFloat = 22) -> UIImage {
        let size = CGSize(width: side, height: side)
        let rendered = UIGraphicsImageRenderer(size: size).image { _ in
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: side * 0.24).addClip()
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return rendered.withRenderingMode(.alwaysOriginal)
    }
}

/// The one source row everywhere (Watching from, Where to watch, the player's rows and Playing from): the icon,
/// the name, then the kind capsule. The caller sets the font.
struct SourceLabel: View {
    let name: String
    var kind: WatchSourceKind?
    var iconURL: String?
    var size: CGFloat = 22
    var onDark = false
    var spacing: CGFloat = 8

    var body: some View {
        HStack(spacing: spacing) {
            WatchSourceIcon(kind: kind, iconURL: iconURL, size: size, onDark: onDark)
            Text(name).lineLimit(1).truncationMode(.tail)
            if let kind {
                SourceKindCapsule(kind: kind).layoutPriority(1)
            }
        }
    }
}

/// "Playing from <icon> AnimeUnity CloudStream": the quiet line in the player (and under the spinner while the
/// stream opens). VoiceOver reads "Playing from AnimeUnity, CloudStream".
struct PlayingFromLabel: View {
    let source: WatchSourceInfo
    var capsule = false

    var body: some View {
        HStack(spacing: 6) {
            Text("Playing from").foregroundStyle(.white.opacity(0.6))
            SourceLabel(name: source.name, kind: source.kind, iconURL: source.iconURL, size: 20, onDark: true,
                        spacing: 6)
                .foregroundStyle(.white.opacity(0.85))
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, capsule ? 10 : 0)
        .padding(.vertical, capsule ? 5 : 0)
        .background {
            if capsule {
                ReaderGlass(shape: Capsule(), tint: 0.3)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(source.playingSpoken)
        .accessibilityIdentifier("player.playingFrom")
    }
}
