import SwiftUI

/// J2K's library filter bar (`FilterBottomSheet`): a horizontal row of tag groups, each a pill of
/// options where tapping one includes it (the first option) or excludes it (the second) and hides
/// the rest, active groups first, then "Clear filters".
struct LibraryFilterBar: View {
    /// The series types present in the library besides manga.
    let seriesTypes: [LibraryLogic.SeriesType]
    /// Whether a tracker is logged in; J2K only offers the tracked filter then.
    let hasTracking: Bool

    @Environment(AppPreferences.self) private var preferences
    @Environment(\.palette) private var palette
    /// J2K's `filter_order`: the order of the groups, by letter.
    @AppStorage("filter_order") private var order = LibraryFilterBar.defaultOrder

    /// J2K's `FilterBottomSheet.Filters.DEFAULT_ORDER`.
    nonisolated static let defaultOrder = "urdcmbt"

    /// One tag group: J2K's `FilterTagGroup`.
    struct Group: Identifiable, Equatable {
        let key: Character
        let options: [String]
        let selected: Int?

        var id: Character {
            key
        }
    }

    var body: some View {
        let filters = preferences.libraryFilters()
        let groups = Self.groups(
            filters,
            seriesTypes: seriesTypes,
            hasTracking: hasTracking,
            order: order
        )
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // Active filters lead, as J2K's groups do.
                if filters.stalled {
                    stalledPill(on: true)
                }
                ForEach(groups) { group in
                    FilterTagGroupView(group: group) { index in
                        var updated = filters
                        Self.apply(group.key, index: index, seriesTypes: seriesTypes, to: &updated)
                        preferences.setLibraryFilters(updated)
                    }
                }
                if !filters.stalled, LibraryInsightsSettings.shared.stalledEnabled {
                    stalledPill(on: false)
                }
                if filters.activeCount > 0 {
                    Button {
                        preferences.clearLibraryFilters()
                    } label: {
                        Label("Clear", systemImage: "xmark")
                            .font(.subheadline.weight(.semibold))
                            .labelStyle(ClearLabelStyle())
                            .foregroundStyle(palette.readableAccent(on: palette.background))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 7)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel("Clear filters")
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .animation(.snappy(duration: 0.2), value: groups)
        .animation(.snappy(duration: 0.2), value: filters.stalled)
        .background(palette.background)
    }

    /// The stalled series quick filter (see Settings → Library); not one of J2K's groups.
    private func stalledPill(on: Bool) -> some View {
        FilterTagGroupView(group: Group(key: "s", options: ["Stalled"], selected: on ? 0 : nil)) { index in
            LibraryInsightsSettings.shared.stalledFilter = index != nil
        }
    }

    // MARK: Logic

    /// The groups to show, in `filter_order` with active groups moved to the front, as J2K's `reSortViews`.
    nonisolated static func groups(
        _ filters: LibraryLogic.Filters,
        seriesTypes: [LibraryLogic.SeriesType],
        hasTracking: Bool,
        order: String
    ) -> [Group] {
        var keys: [Character] = []
        for key in order + defaultOrder where !keys.contains(key) && defaultOrder.contains(key) {
            keys.append(key)
        }
        let triStates: [Character: ([String], Int)] = [
            "r": (["Unread", "Read"], filters.unread <= 2 ? filters.unread : 0),
            "d": (["Downloaded", "Not downloaded"], filters.downloaded),
            "c": (["Completed", "Ongoing"], filters.completed),
            "b": (["Bookmarked", "Not bookmarked"], filters.bookmarked),
            "t": (["Tracked", "Not tracked"], filters.tracked),
        ]
        let groups = keys.compactMap { key -> Group? in
            switch key {
            case "u":
                return Group(
                    key: key,
                    options: ["Not started", "In progress"],
                    selected: filters.unread >= 3 ? filters.unread - 3 : nil
                )
            case "m":
                let types = typeOptions(seriesTypes, selected: filters.mangaType)
                guard types.count > 1 || filters.mangaType != 0 else { return nil }
                return Group(
                    key: key,
                    options: types.map(\.title),
                    selected: types.firstIndex { $0.rawValue == filters.mangaType }
                )
            case "t" where !hasTracking && filters.tracked == 0:
                return nil
            default:
                return triStates[key].map { tri(key, $0.0, $0.1) }
            }
        }
        return groups.filter { $0.selected != nil } + groups.filter { $0.selected == nil }
    }

    /// Stores a tap on a group: `index` is the chosen option, nil when it was turned off.
    nonisolated static func apply(
        _ key: Character,
        index: Int?,
        seriesTypes: [LibraryLogic.SeriesType],
        to filters: inout LibraryLogic.Filters
    ) {
        let value = index.map { $0 + 1 } ?? 0
        switch key {
        // Read progress and unread share J2K's `filterUnread`; choosing one resets the other.
        case "u": filters.unread = index.map { $0 + 3 } ?? 0
        case "r": filters.unread = value
        case "d": filters.downloaded = value
        case "c": filters.completed = value
        case "b": filters.bookmarked = value
        case "t": filters.tracked = value
        case "m":
            let types = typeOptions(seriesTypes, selected: filters.mangaType)
            filters.mangaType = index.flatMap { types.indices.contains($0) ? types[$0].rawValue : nil } ?? 0
        default: break
        }
    }

    /// Manga, then the types found in the library, keeping a chosen type even if none are left.
    private nonisolated static func typeOptions(
        _ seriesTypes: [LibraryLogic.SeriesType],
        selected: Int
    ) -> [LibraryLogic.SeriesType] {
        var types: [LibraryLogic.SeriesType] = [.manga] + seriesTypes.filter { $0 != .manga }
        if let chosen = LibraryLogic.SeriesType(rawValue: selected), !types.contains(chosen) {
            types.append(chosen)
        }
        return types
    }

    private nonisolated static func tri(_ key: Character, _ options: [String], _ state: Int) -> Group {
        Group(key: key, options: options, selected: (1 ... 2).contains(state) ? state - 1 : nil)
    }
}

/// A pill of options separated by thin rules on the theme's card colour; once one is chosen
/// only it shows, filled with the theme colour and with a mark to turn it off.
private struct FilterTagGroupView: View {
    let group: LibraryFilterBar.Group
    let onSelect: (Int?) -> Void

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let card = palette.card(dark: colorScheme == .dark)
        HStack(spacing: 0) {
            ForEach(Array(group.options.enumerated()), id: \.offset) { index, title in
                if group.selected == nil || group.selected == index {
                    if index > 0, group.selected == nil {
                        Rectangle()
                            .fill(palette.onSurface.opacity(0.12))
                            .frame(width: 1, height: 16)
                    }
                    Button {
                        onSelect(group.selected == index ? nil : index)
                    } label: {
                        HStack(spacing: 5) {
                            Text(title)
                            if group.selected == index {
                                Image(systemName: "xmark").font(.system(size: 9, weight: .heavy))
                            }
                        }
                        .font(.subheadline.weight(group.selected == index ? .semibold : .medium))
                        .foregroundStyle(group.selected == index ? palette.onPrimary : Color.primary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(group.selected == index ? .isSelected : [])
                }
            }
        }
        .background {
            Capsule().fill(group.selected == nil ? card : palette.primary)
        }
        .overlay {
            Capsule().strokeBorder(palette.onSurface.opacity(group.selected == nil ? 0.08 : 0), lineWidth: 0.5)
        }
        .fixedSize()
    }
}

/// An icon then a title, tight, for the clear button.
private struct ClearLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 11, weight: .bold))
            configuration.title
        }
    }
}

extension AppPreferences {
    func setLibraryFilters(_ filters: LibraryLogic.Filters) {
        if filterUnread != filters.unread {
            filterUnread = filters.unread
        }
        if filterDownloaded != filters.downloaded {
            filterDownloaded = filters.downloaded
        }
        if filterCompleted != filters.completed {
            filterCompleted = filters.completed
        }
        if filterTracked != filters.tracked {
            filterTracked = filters.tracked
        }
        if filterBookmarked != filters.bookmarked {
            filterBookmarked = filters.bookmarked
        }
        if filterMangaType != filters.mangaType {
            filterMangaType = filters.mangaType
        }
    }
}
