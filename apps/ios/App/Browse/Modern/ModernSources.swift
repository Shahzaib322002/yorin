import SwiftUI

// Modern Browse's pinned sources strip and sources grid.

/// A source in the pinned strip or the grid.
struct SourceTileItem: Identifiable, Hashable {
    let id: String
    let name: String
    var iconURL: URL?
    /// "English", "Movies · Shows"…
    var subtitle: String?
    /// The language code, for the grid's chips; nil for add-ons.
    var lang: String?
    var pinned = false
    var badge: String?
    var isNSFW = false
}

/// "Your sources": big icons in a row with their names, then More, which opens the extensions.
struct SourceQuickStrip<ItemMenu: View>: View {
    let title: String
    let sources: [SourceTileItem]
    let open: (SourceTileItem) -> Void
    let manage: () -> Void
    @ViewBuilder var itemMenu: (SourceTileItem) -> ItemMenu

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .caption) private var tileWidth: CGFloat = 74

    var body: some View {
        // Sources that share a name (one per language) get their language on the icon.
        let languages = BrowseLayoutLogic.languageBadges(sources)
        VStack(alignment: .leading, spacing: 12) {
            ModernSectionHeader(title: title)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(sources) { source in
                        Button {
                            open(source)
                        } label: {
                            tile(name: source.name, badge: source.badge) {
                                SourceIcon(name: source.name, url: source.iconURL, size: 60)
                                    .background(
                                        palette.card(dark: colorScheme == .dark),
                                        in: RoundedRectangle(cornerRadius: 60 * 0.22, style: .continuous)
                                    )
                                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.4 : 0.12), radius: 6, y: 3)
                                    .overlay(alignment: .topTrailing) {
                                        if source.pinned {
                                            Image(systemName: "pin.fill")
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(palette.onPrimary)
                                                .frame(width: 20, height: 20)
                                                .background(palette.primary, in: Circle())
                                                .overlay(Circle().strokeBorder(palette.background, lineWidth: 2))
                                                .offset(x: 5, y: -5)
                                        }
                                    }
                                    .overlay(alignment: .bottomTrailing) {
                                        if let language = languages[source.id] {
                                            Text(language)
                                                .font(.system(size: 10, weight: .heavy))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 2)
                                                .background(.black.opacity(0.7), in: Capsule())
                                                .overlay(Capsule().strokeBorder(palette.background, lineWidth: 1.5))
                                                .offset(x: 6, y: 4)
                                        }
                                    }
                            }
                        }
                        .buttonStyle(.plain)
                        .contextMenu { itemMenu(source) }
                        .accessibilityLabel(AccessibilityText.join([
                            source.name,
                            languages[source.id].map { _ in SourceSections.languageName(source.lang ?? "") },
                            source.pinned ? "Pinned" : nil, source.badge,
                        ]))
                    }
                    Button(action: manage) {
                        tile(name: "More", badge: nil) {
                            Image(systemName: "plus")
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(palette.primary)
                                .frame(width: 60, height: 60)
                                .background(
                                    palette.card(dark: colorScheme == .dark),
                                    in: RoundedRectangle(cornerRadius: 60 * 0.22, style: .continuous)
                                )
                                .overlay {
                                    RoundedRectangle(cornerRadius: 60 * 0.22, style: .continuous)
                                        .strokeBorder(
                                            palette.primary.opacity(0.25),
                                            style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                                        )
                                }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add sources")
                }
                .padding(.horizontal, ModernMetrics.gutter)
                .padding(.vertical, 6)
            }
            .scrollClipDisabled()
        }
    }

    private func tile(name: String, badge: String?, @ViewBuilder icon: () -> some View) -> some View {
        VStack(spacing: 6) {
            icon()
            Text(name)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            if let badge {
                Text(badge)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.readableAccent(on: palette.background))
                    .lineLimit(1)
            }
        }
        .frame(width: tileWidth)
    }
}

/// Every source as a compact tile in two columns, with language capsules over it when there's more than one.
struct SourcesGridSection<ItemMenu: View>: View {
    let title: String
    let sources: [SourceTileItem]
    let open: (SourceTileItem) -> Void
    @ViewBuilder var itemMenu: (SourceTileItem) -> ItemMenu

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var language: String?

    private var languages: [String] {
        SourceSections.sortedLanguages(Set(sources.compactMap(\.lang)))
    }

    private var shown: [SourceTileItem] {
        guard let language else { return sources }
        return sources.filter { $0.lang == language }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ModernSectionHeader(title: title, caption: "\(sources.count) installed")
            if languages.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        chip("All", selected: language == nil) { language = nil }
                        ForEach(languages, id: \.self) { code in
                            chip(SourceSections.languageName(code), selected: language == code) {
                                language = language == code ? nil : code
                            }
                        }
                    }
                    .padding(.horizontal, ModernMetrics.gutter)
                }
            }
            let columns = typeSize.isAccessibilitySize
                ? [GridItem(.flexible())]
                : [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(shown) { source in
                    Button {
                        open(source)
                    } label: {
                        tile(source)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { itemMenu(source) }
                }
            }
            .padding(.horizontal, ModernMetrics.gutter)
        }
    }

    private func tile(_ source: SourceTileItem) -> some View {
        HStack(spacing: 10) {
            SourceIcon(name: source.name, url: source.iconURL, size: 36)
                .overlay(alignment: .bottomTrailing) {
                    if let id = Int64(source.id) {
                        SourceHealthDotView(sourceID: id).offset(x: 3, y: 3)
                    }
                }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(source.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if source.isNSFW {
                        Text("18+")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.red)
                    }
                }
                if let subtitle = source.subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if source.pinned {
                Image(systemName: "pin.fill")
                    .font(.caption2)
                    .foregroundStyle(palette.primary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            palette.card(dark: colorScheme == .dark),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AccessibilityText.join([
            source.name, source.subtitle, source.pinned ? "Pinned" : nil, source.isNSFW ? "Adult content" : nil,
        ]))
        .accessibilityAddTraits(.isButton)
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(selected ? palette.onPrimary : .primary)
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .background(
                    selected ? AnyShapeStyle(palette.primary) : AnyShapeStyle(.primary.opacity(0.06)),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Modern Browse in Anime and Movies & TV: the Jellyfin / Emby servers and the shared folders as source grids, each
/// opening its library on this tab. Nothing when there are none.
struct ModernServerGrids: View {
    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate

    var body: some View {
        let servers = app.media.jellyfin.servers
        if !servers.isEmpty {
            SourcesGridSection(
                title: "Your servers",
                sources: servers.map {
                    SourceTileItem(id: String($0.sourceID), name: $0.name, subtitle: $0.subtitle)
                },
                open: { tile in Int64(tile.id).map { navigate(.mediaServer(sourceID: $0)) } },
                itemMenu: { _ in EmptyView() }
            )
        }
        let shares = app.media.shares.shares
        if !shares.isEmpty {
            SourcesGridSection(
                title: "Shared folders",
                sources: shares.map {
                    SourceTileItem(id: String($0.sourceID), name: $0.name, subtitle: $0.subtitle)
                },
                open: { tile in Int64(tile.id).map { navigate(.mediaShare(sourceID: $0, path: "/")) } },
                itemMenu: { _ in EmptyView() }
            )
        }
    }
}
