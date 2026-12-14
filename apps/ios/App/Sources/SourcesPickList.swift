// swiftlint:disable file_length type_body_length function_body_length line_length cyclomatic_complexity
import MangaCore
import SwiftUI

/// What is ticked and folded in a pick list. Shared by the Add sheet and the big-repo page, so ticks survive
/// going from one to the other.
@MainActor
@Observable
final class SourcePickState {
    var ticked: Set<String> = []
    /// Languages the user opened or closed, against their default (your languages open, the rest folded).
    var flipped: Set<String> = []
    /// Languages showing all their rows instead of the first five.
    var showingAll: Set<String> = []
    var query = ""
    var order = SourceOrder.popular
    var onlyNew = false

    func toggle(_ id: String) {
        if ticked.contains(id) {
            ticked.remove(id)
        } else {
            ticked.insert(id)
        }
        Haptics.play(.selection)
    }
}

/// The sources of a repo by language: your languages open (5 rows, then "Show N more"), the others folded with
/// counts. A lazy list, so a repo of any size opens at once.
struct SourcesPickList: View {
    let items: [AvailableItem]
    let languages: [String]
    var state: SourcePickState
    /// In the Add sheet, a quieter list: no header counts of installed rows.
    var showsInstalled = true

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    private var queue = SourceInstallQueue.shared

    init(items: [AvailableItem], languages: [String], state: SourcePickState, showsInstalled: Bool = true) {
        self.items = items
        self.languages = languages
        self.state = state
        self.showsInstalled = showsInstalled
    }

    private var visibleItems: [AvailableItem] {
        let query = state.query.trimmingCharacters(in: .whitespaces)
        return items.filter { item in
            (query.isEmpty || item.name.localizedCaseInsensitiveContains(query))
                && !(state.onlyNew && item.installed)
        }
    }

    /// The groups; installed rows stay in the list (marked) unless "Not installed" is on.
    var groups: SourceGroups {
        SourceGrouping.groupAvailable(
            visibleItems.map { $0.grouping(markingInstalled: state.onlyNew) },
            languages: languages,
            order: state.order
        )
    }

    var body: some View {
        let groups = groups
        let byID = Dictionary(visibleItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        LazyVStack(spacing: 10) {
            ForEach(groups.sections, id: \.lang) { section in
                sectionCard(section, byID: byID)
            }
            if groups.leftOut > 0 {
                Text("\(groups.leftOut) source\(groups.leftOut == 1 ? "" : "s") that don't run on this device "
                    + "\(groups.leftOut == 1 ? "is" : "are") left out.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            if groups.sections.isEmpty {
                Text(state.query.isEmpty ? "Nothing to show." : "Nothing matches “\(state.query)”.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(20)
            }
        }
    }

    private func isOpen(_ section: SourceSection) -> Bool {
        // Searching opens everything that matches.
        if !state.query.isEmpty {
            return true
        }
        return section.open != state.flipped.contains(section.lang)
    }

    private func sectionCard(_ section: SourceSection, byID: [String: AvailableItem]) -> some View {
        let open = isOpen(section)
        let picked = section.ids.count { state.ticked.contains($0) }
        let shown = open
            ? (state.showingAll.contains(section.lang) || !state.query.isEmpty
                ? section.ids.count : max(section.visible, min(SourceGrouping.previewRows, section.count)))
            : 0
        return VStack(spacing: 0) {
            Button {
                withAnimation(.snappy) {
                    if state.flipped.contains(section.lang) {
                        state.flipped.remove(section.lang)
                    } else {
                        state.flipped.insert(section.lang)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                    Text(SourceSections.languageName(section.lang)).font(.body.weight(.semibold))
                    if picked > 0 {
                        Text("\(picked) picked")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.readableAccent(on: palette.background))
                    }
                    Spacer()
                    Text(section.count, format: .number).font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(open ? "Folds this language" : "Opens this language")
            if open {
                ForEach(section.ids.prefix(shown), id: \.self) { id in
                    if let item = byID[id] {
                        Divider().padding(.leading, 14)
                        row(item)
                    }
                }
                if shown < section.ids.count {
                    Divider().padding(.leading, 14)
                    Button {
                        withAnimation(.snappy) { _ = state.showingAll.insert(section.lang) }
                    } label: {
                        Text("Show \(section.ids.count - shown) more")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.readableAccent(on: palette.background))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .sourcesCard()
    }

    private func row(_ item: AvailableItem) -> some View {
        let installing = queue.state(item.id)
        return Button {
            guard !item.installed, !installing.isActive else { return }
            state.toggle(item.id)
        } label: {
            HStack(spacing: 12) {
                if item.installed || installing == .done {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.green)
                        .frame(width: 24, height: 24)
                } else if installing.isActive {
                    SourceGetControl(state: installing) {}.frame(width: 24, height: 24)
                } else {
                    SourceCheckbox(on: state.ticked.contains(item.id))
                }
                SourceIcon(name: item.name, url: item.iconURL, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.name).font(.body.weight(.semibold)).lineLimit(1)
                        if item.popular {
                            SourceKindBadge(text: "POPULAR")
                        }
                        if item.unverified {
                            SourceKindBadge(text: "UNVERIFIED")
                        }
                    }
                    Text(item.installed ? item.detail + " · Installed" : item.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(state.ticked.contains(item.id) ? .isSelected : [])
    }
}

/// A big repo on its own page: search within it, Popular, A–Z, Newest and Not installed, a lazy list grouped by
/// language, and Install N at the bottom. Also lists "all available" sources when no one repo is given.
struct SourcesRepoPage: View {
    let title: String
    let subtitle: String
    let items: [AvailableItem]
    /// Called with the sources to install; the sheet or page that opened this decides what else happens.
    var install: ([AvailableItem]) -> Void
    var state: SourcePickState

    @Environment(AppPreferences.self) private var preferences
    @Environment(\.palette) private var palette
    @FocusState private var searching: Bool

    init(
        title: String,
        subtitle: String,
        items: [AvailableItem],
        state: SourcePickState = SourcePickState(),
        install: @escaping ([AvailableItem]) -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.items = items
        self.state = state
        self.install = install
    }

    private var languages: [String] {
        SourceSections.sortedLanguages(preferences.enabledLanguages)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.largeTitle.weight(.heavy))
                    Text(subtitle).font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                searchField
                orderChips
                SourcesPickList(items: items, languages: languages, state: state)
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                Text("Your languages open first; the rest stay folded. Each list loads as you scroll, so a repo of "
                    + "any size opens at once.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 24)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .themedBackground()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { bottomBar }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search \(items.count) sources", text: Binding(get: { state.query }, set: { state.query = $0 }))
                .focused($searching)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !state.query.isEmpty {
                Button { state.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 20)
        .padding(.top, 14)
    }

    private var orderChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip("Popular", on: state.order == .popular && !state.onlyNew) {
                    state.order = .popular
                    state.onlyNew = false
                }
                chip("A–Z", on: state.order == .az && !state.onlyNew) {
                    state.order = .az
                    state.onlyNew = false
                }
                chip("Newest", on: state.order == .newest && !state.onlyNew) {
                    state.order = .newest
                    state.onlyNew = false
                }
                chip("Not installed", on: state.onlyNew) { state.onlyNew.toggle() }
            }
            .padding(.horizontal, 20)
        }
        .padding(.top, 10)
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(on ? .semibold : .medium))
                .foregroundStyle(on ? Color(.systemBackground) : Color.primary)
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .background(on ? Color.primary : Color.primary.opacity(0.08), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var chosen: [AvailableItem] {
        items.filter { state.ticked.contains($0.id) && !$0.installed }
    }

    @ViewBuilder
    private var bottomBar: some View {
        let chosen = chosen
        if !chosen.isEmpty {
            HStack(spacing: 10) {
                Button("Install \(chosen.count)") {
                    install(chosen)
                    state.ticked = []
                }
                .buttonStyle(SourcesPrimaryButtonStyle())
                Button("Clear") { state.ticked = [] }
                    .buttonStyle(SourcesSecondaryButtonStyle())
                    .frame(width: 100)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
        }
    }
}
