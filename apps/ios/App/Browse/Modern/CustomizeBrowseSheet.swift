import MediaCore
import SwiftUI

/// What a mode's Modern Browse can show, for Customize: every section id with its title and icon, which ones are
/// on until the user decides, and the sources that can be pinned.
@MainActor
struct BrowseSectionCatalog {
    struct Entry: Identifiable {
        let id: String
        let title: String
        let systemImage: String
        /// A source's icon, for source shelves.
        var iconURL: URL?
        var isShelf = false
    }

    let mode: MediaMode
    let entries: [Entry]
    let defaultVisible: (String) -> Bool

    var available: [String] {
        entries.map(\.id)
    }

    func entry(_ id: String) -> Entry? {
        entries.first { $0.id == id }
    }

    // swiftlint:disable:next function_body_length
    static func make(mode: MediaMode, app: AppModel, preferences: AppPreferences) -> BrowseSectionCatalog {
        let fixed = BrowseSection.fixed(for: mode).map { id in
            Entry(id: id, title: title(id, mode: mode), systemImage: systemImage(id))
        }
        switch mode {
        case .manga:
            let sources = app.sources.map(SourceItem.init)
                .filter {
                    !preferences.hiddenSources.contains(String($0.id)) && preferences.enabledLanguages.contains($0.lang)
                }
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            let auto = Set(BrowseLayoutLogic.defaultMangaShelves(
                sources: sources.map(\.id),
                pinned: preferences.pinnedSources,
                lastUsed: preferences.lastUsedSource
            ).map(BrowseSection.sourceShelf))
            let shelves = sources.map {
                Entry(
                    id: BrowseSection.sourceShelf($0.id),
                    title: $0.name,
                    systemImage: "rectangle.stack",
                    iconURL: $0.iconURL,
                    isShelf: true
                )
            }
            return BrowseSectionCatalog(mode: mode, entries: fixed + shelves) { id in
                BrowseSection.sourceID(of: id) == nil || auto.contains(id)
            }
        case .anime:
            let shelves = app.media.sources(for: .anime).map {
                Entry(
                    id: BrowseSection.sourceShelf($0.id),
                    title: "Latest on \($0.name)",
                    systemImage: "rectangle.stack",
                    iconURL: $0.iconURL,
                    isShelf: true
                )
            }
            return BrowseSectionCatalog(mode: mode, entries: fixed + shelves) { _ in true }
        case .moviesTV:
            let rows = TvDiscoverRows.catalogRows(
                app.media.stremio.refs,
                year: Calendar.current.component(.year, from: Date())
            )
            let shelves = rows.map { row in
                Entry(
                    id: row.id,
                    title: TVDiscoverModel.fixedTitles[row.id]
                        ?? "\(row.catalog.name) · \(TVDiscoverModel.typeName(row.catalog.type)) · \(row.addon.name)",
                    systemImage: "rectangle.stack",
                    isShelf: true
                )
            }
            return BrowseSectionCatalog(mode: mode, entries: fixed + shelves) { _ in true }
        case .novels:
            return BrowseSectionCatalog(mode: mode, entries: fixed) { _ in true }
        }
    }

    static func title(_ id: String, mode: MediaMode) -> String {
        switch id {
        case BrowseSection.continueReading: mode == .manga ? "Continue reading" : "Continue watching"
        case BrowseSection.pinnedSources: mode == .moviesTV ? "Your add-ons" : "Pinned sources"
        case BrowseSection.allSources: mode == .moviesTV ? "All add-ons" : "All sources"
        case BrowseSection.schedule: "Schedule"
        default:
            DiscoverRow(rawValue: id)?.title ?? TVDiscoverModel.fixedTitles[id] ?? id
        }
    }

    static let systemImages: [String: String] = [
        BrowseSection.schedule: "calendar",
        BrowseSection.continueReading: "clock.arrow.circlepath",
        BrowseSection.pinnedSources: "pin",
        BrowseSection.allSources: "square.grid.2x2",
        "trending": "flame",
        "season": "leaf",
        "because": "sparkles",
        "popular": "star",
        "top_rated": "trophy",
        "genres": "tag",
        "recommended": "hand.thumbsup",
    ]

    static func systemImage(_ id: String) -> String {
        systemImages[id] ?? "rectangle.stack"
    }
}

/// Customize Browse as a sheet from the Browse page.
struct CustomizeBrowseSheet: View {
    let mode: MediaMode
    var startsLarge = false

    @Environment(\.dismiss) private var dismiss
    @State private var detent: PresentationDetent?
    @Environment(\.palette) private var palette

    var body: some View {
        NavigationStack {
            CustomizeBrowseForm(mode: mode)
                .navigationTitle("Customize Browse")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .browseAccent(mode, base: palette)
        .presentationDetents(
            [.medium, .large],
            selection: Binding { detent ?? (startsLarge ? .large : .medium) } set: { detent = $0 }
        )
        .presentationDragIndicator(.visible)
        .formSheetSizing()
    }
}

/// Settings › Browse › Customize Browse: the same form, with a mode picker while media is on.
struct CustomizeBrowsePage: View {
    @State private var mode = MediaModeStore.shared.mode
    private var modes = MediaModeStore.shared

    var body: some View {
        CustomizeBrowseForm(mode: mode, modePicker: modes.featureEnabled ? $mode : nil)
            .navigationTitle("Customize Browse")
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// The style, the look (cards, cover size, hero), sections to show and their order, pins, and Reset.
struct CustomizeBrowseForm: View {
    let mode: MediaMode
    var modePicker: Binding<MediaMode>?

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.palette) private var palette
    @State private var confirmingReset = false
    private var store = BrowseStyleStore.shared

    init(mode: MediaMode, modePicker: Binding<MediaMode>? = nil) {
        self.mode = mode
        self.modePicker = modePicker
    }

    private var layout: BrowseLayout {
        store.layout(for: mode)
    }

    var body: some View {
        let catalog = BrowseSectionCatalog.make(mode: mode, app: app, preferences: preferences)
        List {
            Section {
                BrowseStylePicker()
                    .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
            } footer: {
                Text(store.style.summary)
            }
            .themedRows()
            if let modePicker {
                Section {
                    Picker("Mode", selection: modePicker) {
                        ForEach(MediaModeStore.shared.visibleModes) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } footer: {
                    Text("Each mode keeps its own Modern layout.")
                }
            }
            lookSection
            sectionsSection(catalog)
            sourcesSection(catalog)
            Section {
                Button("Reset to default", role: .destructive) { confirmingReset = true }
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("browse.customize.reset")
            } footer: {
                Text(
                    "Puts back the default sections, order and look for \(mode.title). "
                        + "Pins in Manga stay, as Traditional uses them too."
                )
            }
            .themedRows()
        }
        .listStyle(.insetGrouped)
        .themedBackground()
        .confirmationDialog("Reset \(mode.title) Browse?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Reset to default", role: .destructive) {
                withAnimation(.snappy) { store.reset(mode) }
                Haptics.play(.success)
            }
        }
        .accessibilityIdentifier("browse.customize")
    }

    // MARK: Look

    private var lookSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text("Cards").font(.subheadline.weight(.semibold))
                HStack(spacing: 10) {
                    ForEach(BrowseCardStyle.allCases) { style in
                        CardStyleOption(style: style, selected: layout.cardStyle == style) {
                            Haptics.play(.selection)
                            withAnimation(.snappy) { store.update(mode) { $0.cardStyle = style } }
                        }
                    }
                }
            }
            .padding(.vertical, 4)
            VStack(alignment: .leading, spacing: 10) {
                Text("Cover size").font(.subheadline.weight(.semibold))
                Picker("Cover size", selection: Binding {
                    layout.coverSize
                } set: { size in
                    withAnimation(.snappy) { store.update(mode) { $0.coverSize = size } }
                }) {
                    ForEach(BrowseCoverSize.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(.vertical, 4)
            Toggle(isOn: Binding { layout.showsHero } set: { shown in store.update(mode) { $0.showsHero = shown } }) {
                Label("Featured carousel", systemImage: "rectangle.on.rectangle.angled")
            }
        } header: {
            Text("Look")
        } footer: {
            Text("The carousel shows \(heroSource) over the blurred art. It stays still with Reduce Motion.")
        }
        .themedRows()
        .disabled(store.style == .traditional)
    }

    private var heroSource: String {
        switch mode {
        case .manga: "the first shelf's titles"
        case .anime: "trending anime"
        case .moviesTV: "top rated movies"
        case .novels: "popular novels"
        }
    }

    // MARK: Sections

    /// Fixed sections and shelves that are on, in the page's order; manga shelves that are off are listed under
    /// Source shelves instead, so a long source list doesn't bury the rest.
    private func listedIDs(_ catalog: BrowseSectionCatalog) -> [String] {
        BrowseLayoutLogic.ordered(
            stored: layout.order,
            available: catalog.available,
            defaults: BrowseSection.defaultOrder(for: mode)
        )
        .filter { id in
            guard mode == .manga, catalog.entry(id)?.isShelf == true else { return true }
            return isOn(id, catalog)
        }
    }

    private func isOn(_ id: String, _ catalog: BrowseSectionCatalog) -> Bool {
        BrowseLayoutLogic.isVisible(id, layout: layout, defaultVisible: catalog.defaultVisible)
    }

    private func sectionsSection(_ catalog: BrowseSectionCatalog) -> some View {
        let ids = listedIDs(catalog)
        return Section {
            ForEach(ids, id: \.self) { id in
                if let entry = catalog.entry(id) {
                    Toggle(isOn: Binding {
                        isOn(id, catalog)
                    } set: { on in
                        withAnimation(.snappy) { store.update(mode) { $0.visibility[id] = on } }
                    }) {
                        HStack(spacing: 10) {
                            if entry.isShelf {
                                SourceIcon(name: entry.title, url: entry.iconURL, size: 24)
                            } else {
                                Image(systemName: entry.systemImage)
                                    .foregroundStyle(palette.primary)
                                    .frame(width: 24)
                            }
                            Text(entry.title).lineLimit(1)
                        }
                    }
                }
            }
            .onMove { source, destination in
                store.update(mode) { $0.order = BrowseLayoutLogic.move(ids, from: source, to: destination) }
            }
        } header: {
            Text("Sections")
        } footer: {
            Text("Drag to reorder. Hidden sections stay off until you switch them back on.")
        }
        .themedRows()
        .environment(\.editMode, .constant(.active))
        .disabled(store.style == .traditional)
    }

    // MARK: Sources

    @ViewBuilder
    private func sourcesSection(_ catalog: BrowseSectionCatalog) -> some View {
        switch mode {
        case .manga:
            let shelves = catalog.entries.filter(\.isShelf)
            if !shelves.isEmpty {
                Section {
                    ForEach(shelves) { entry in
                        let sourceID = BrowseSection.sourceID(of: entry.id) ?? 0
                        let pinned = preferences.pinnedSources.contains(String(sourceID))
                        HStack(spacing: 12) {
                            SourceIcon(name: entry.title, url: entry.iconURL, size: 30)
                            Text(entry.title).lineLimit(1)
                            Spacer(minLength: 8)
                            pinButton(pinned: pinned, name: entry.title) { preferences.togglePinned(sourceID) }
                            shelfButton(on: isOn(entry.id, catalog), name: entry.title) { on in
                                store.update(mode) { $0.visibility[entry.id] = on }
                            }
                        }
                    }
                } header: {
                    Text("Source shelves")
                } footer: {
                    Text(
                        "Each source with a shelf shows its popular titles; choose Latest from the shelf's menu. "
                            + "Pins are shared with Traditional."
                    )
                }
                .themedRows()
                .disabled(store.style == .traditional)
            }
        case .anime:
            pinsSection(
                app.media.sources(for: .anime).map(ModernMediaSources.tile)
                    + ModernMediaSources.cloudStreamTiles(app, pinned: [])
            )
        case .moviesTV:
            pinsSection(app.media.stremio.addons.filter { app.yorinServer.modes(forAddon: $0.key).moviesTV }
                .map { ModernMediaSources.tile(
                    $0,
                    pinned: [],
                    icon: app.yorinServer.iconURL(forAddon: $0.key)
                ) })
        case .novels:
            EmptyView()
        }
    }

    @ViewBuilder
    private func pinsSection(_ sources: [SourceTileItem]) -> some View {
        if !sources.isEmpty {
            Section {
                ForEach(sources, id: \.id) { source in
                    let pinned = layout.pinned.contains(source.id)
                    HStack(spacing: 12) {
                        SourceIcon(name: source.name, url: source.iconURL, size: 30)
                        Text(source.name).lineLimit(1)
                        Spacer(minLength: 8)
                        pinButton(pinned: pinned, name: source.name) {
                            store.update(mode) { $0.pinned = BrowseLayoutLogic.togglePin(source.id, in: $0.pinned) }
                        }
                    }
                }
            } header: {
                Text(mode == .moviesTV ? "Pinned add-ons" : "Pinned sources")
            } footer: {
                Text("Pinned ones come first in the strip at the top.")
            }
            .themedRows()
            .disabled(store.style == .traditional)
        }
    }

    private func pinButton(pinned: Bool, name: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.play(.selection)
            action()
        } label: {
            Image(systemName: pinned ? "pin.fill" : "pin")
                .foregroundStyle(pinned ? palette.primary : .secondary)
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(pinned ? "Unpin \(name)" : "Pin \(name)")
    }

    private func shelfButton(on: Bool, name: String, set: @escaping (Bool) -> Void) -> some View {
        Button {
            Haptics.play(.selection)
            set(!on)
        } label: {
            Text(on ? "Shelf" : "Add")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(on ? palette.onPrimary : palette.readableAccent(on: palette.background))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    on ? AnyShapeStyle(palette.primary) : AnyShapeStyle(palette.primary.opacity(0.12)),
                    in: Capsule()
                )
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(on ? "Remove \(name) shelf" : "Add \(name) shelf")
    }
}

/// Traditional and Modern side by side as small drawings of each page.
struct BrowseStylePicker: View {
    @Environment(\.palette) private var palette
    private var store = BrowseStyleStore.shared

    var body: some View {
        HStack(spacing: 12) {
            ForEach(BrowseStyle.allCases) { style in
                Button {
                    Haptics.play(.selection)
                    withAnimation(.snappy) { store.style = style }
                } label: {
                    VStack(spacing: 8) {
                        StyleThumbnail(style: style)
                            .frame(height: 92)
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(
                                        store.style == style ? palette.primary : Color.primary.opacity(0.1),
                                        lineWidth: store.style == style ? 2.5 : 1
                                    )
                            }
                        HStack(spacing: 5) {
                            Image(systemName: store.style == style ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(store.style == style ? palette.primary : .secondary)
                            Text(style.title).font(.subheadline.weight(.semibold))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(style.title)
                .accessibilityHint(style.summary)
                .accessibilityAddTraits(store.style == style ? .isSelected : [])
                .accessibilityIdentifier("browse.style.\(style.rawValue)")
            }
        }
    }
}

/// A miniature of a Browse style.
private struct StyleThumbnail: View {
    let style: BrowseStyle

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let ink = Color.primary.opacity(0.16)
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(palette.background)
            .overlay(alignment: .topLeading) {
                switch style {
                case .traditional:
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(0 ..< 5, id: \.self) { row in
                            HStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 3).fill(row == 0 ? palette.primary.opacity(0.7) : ink)
                                    .frame(
                                        width: 14,
                                        height: 14
                                    )
                                Capsule().fill(ink).frame(width: row.isMultiple(of: 2) ? 54 : 42, height: 5)
                                Spacer(minLength: 0)
                                Capsule().fill(palette.primary.opacity(0.35)).frame(width: 18, height: 7)
                            }
                        }
                    }
                    .padding(10)
                case .modern:
                    VStack(alignment: .leading, spacing: 6) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(LinearGradient(
                                colors: [palette.primary.opacity(0.85), palette.primary.opacity(0.35)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ))
                            .frame(height: 40)
                        Capsule().fill(ink).frame(width: 40, height: 5)
                        HStack(spacing: 5) {
                            ForEach(0 ..< 4, id: \.self) { index in
                                RoundedRectangle(cornerRadius: 3).fill(index == 0 ? palette.primary.opacity(0.5) : ink)
                                    .frame(
                                        width: 18,
                                        height: 27
                                    )
                            }
                        }
                    }
                    .padding(10)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.3 : 0.06), radius: 4, y: 2)
            .accessibilityHidden(true)
    }
}

/// One card style as a tappable drawing.
private struct CardStyleOption: View {
    let style: BrowseCardStyle
    let selected: Bool
    let action: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                drawing
                    .frame(height: 54)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(
                        selected ? palette.primary.opacity(0.12) : Color.primary.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(selected ? palette.primary : .clear, lineWidth: 2)
                    }
                Text(style.title)
                    .font(.caption.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(style.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("browse.cards.\(style.rawValue)")
    }

    @ViewBuilder
    private var drawing: some View {
        let fill = selected ? palette.primary.opacity(0.75) : Color.primary.opacity(0.25)
        let line = Color.primary.opacity(0.2)
        switch style {
        case .cover:
            HStack(spacing: 4) {
                ForEach(0 ..< 2, id: \.self) { _ in RoundedRectangle(cornerRadius: 3).fill(fill).frame(
                    width: 22,
                    height: 33
                ) }
            }
        case .coverTitle:
            HStack(spacing: 4) {
                ForEach(0 ..< 2, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 3) {
                        RoundedRectangle(cornerRadius: 3).fill(fill).frame(width: 20, height: 30)
                        Capsule().fill(line).frame(width: 18, height: 3)
                        Capsule().fill(line).frame(width: 12, height: 3)
                    }
                }
            }
        case .wide:
            RoundedRectangle(cornerRadius: 4)
                .fill(fill)
                .frame(width: 56, height: 35)
                .overlay(alignment: .bottomLeading) {
                    Capsule().fill(.white.opacity(0.8)).frame(width: 26, height: 3).padding(5)
                }
        }
    }
}
