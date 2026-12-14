import SwiftUI

/// The tabs of the Extensions page: everything at a glance, then one kind each (same split as desktop's Manage
/// sources).
enum ExtensionsTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case all
    case manga
    case anime
    case moviesTV
    case novels
    case books

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .all: "All"
        case .manga: "Manga"
        case .anime: "Anime"
        case .moviesTV: "Movies & TV"
        case .novels: "Books"
        case .books: "Book servers"
        }
    }

    var mode: MediaMode? {
        switch self {
        case .all: nil
        case .manga: .manga
        case .anime: .anime
        case .moviesTV: .moviesTV
        case .novels: .novels
        case .books: nil
        }
    }

    init(mode: MediaMode) {
        switch mode {
        case .manga: self = .manga
        case .anime: self = .anime
        case .moviesTV: self = .moviesTV
        case .novels: self = .novels
        }
    }
}

/// The one Extensions page: a tab per kind (All, Manga, Anime, Movies & TV, Novels), each showing that kind's
/// repositories, installed sources, updates and what is available, by reusing the kind's own screen. Every Browse
/// screen opens it on its own tab.
struct ExtensionsHubView: View {
    @Environment(\.palette) private var palette
    @State private var tab: ExtensionsTab

    init(tab: ExtensionsTab = .all) {
        _tab = State(initialValue: tab)
    }

    var body: some View {
        VStack(spacing: 0) {
            tabs
            content
        }
        .themedBackground()
        .navigationTitle("Extensions")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var tabs: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ExtensionsTab.allCases) { item in
                        let selected = tab == item
                        let accent = item.mode?.tint ?? palette.primary
                        Button {
                            Motion.animate(.easeInOut(duration: 0.2)) { tab = item }
                            Haptics.play(.selection)
                        } label: {
                            Text(item.title)
                                .font(.subheadline.weight(selected ? .semibold : .medium))
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .background(
                                    selected ? accent : Color.clear,
                                    in: Capsule()
                                )
                                .background(Capsule().strokeBorder(Color.primary.opacity(selected ? 0 : 0.18)))
                                .foregroundStyle(selected ? (item == .novels ? Color.novelsOnAccent : Color.white) :
                                    Color.primary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("extensions-tab-\(item.rawValue)")
                        .id(item)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
            .onAppear { proxy.scrollTo(tab, anchor: .center) }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .all:
            ExtensionsOverview { tab = $0 }
        case .manga:
            ExtensionsView(showsDone: false, embedded: true)
        case .anime:
            ManageSourcesView(mode: .anime, embedded: true).id(tab)
        case .moviesTV:
            ManageSourcesView(mode: .moviesTV, embedded: true).id(tab)
        case .novels, .books:
            NovelManageSourcesView()
        }
    }
}

/// The All tab: one card per kind with what is installed, each opening that kind's tab.
private struct ExtensionsOverview: View {
    let select: (ExtensionsTab) -> Void

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @State private var stores: [MediaMode: ManageSourcesStore] = [
        .manga: ManageSourcesStore(), .anime: ManageSourcesStore(), .moviesTV: ManageSourcesStore(),
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                ForEach([ExtensionsTab.manga, .anime, .moviesTV, .novels]) { tab in
                    Button {
                        select(tab)
                    } label: {
                        card(tab)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("extensions-card-\(tab.rawValue)")
                }
                Text("Extensions are installed from repositories you add. Yorin doesn't provide any.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            .padding(16)
        }
        .task {
            await app.novels.refresh()
            for mode in [MediaMode.manga, .anime, .moviesTV] {
                await stores[mode]?.load(mode: mode, app: app, preferences: preferences)
            }
        }
    }

    private func summary(_ tab: ExtensionsTab) -> String {
        guard let mode = tab.mode else { return "" }
        let sources: Int
        let repositories: Int
        if mode == .novels {
            sources = app.novels.installed.count + app.novels.corrupt.count
            repositories = -1
        } else {
            let items = stores[mode]?.items ?? []
            sources = items.filter { $0.section == .sources }.count
            repositories = items.filter { $0.section == .repositories }.count
        }
        var text = sources == 1 ? "1 source installed" : "\(sources) sources installed"
        if repositories >= 0 {
            text += " \u{B7} " + (repositories == 1 ? "1 repository" : "\(repositories) repositories")
        }
        return text
    }

    private func card(_ tab: ExtensionsTab) -> some View {
        let accent = tab.mode?.tint ?? palette.primary
        return HStack(spacing: 14) {
            Image(systemName: tab.mode?.systemImage ?? "shippingbox")
                .font(.title3)
                .foregroundStyle(accent)
                .frame(width: 44, height: 44)
                .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(tab.title).font(.headline)
                Text(summary(tab)).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(
            palette.card(dark: colorScheme == .dark),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// The Extensions icon in a Browse screen's top bar: opens the Extensions page on that screen's tab.
    func extensionsButton(mode: MediaMode) -> some View {
        modifier(ExtensionsButton(mode: mode))
    }
}

private struct ExtensionsButton: ViewModifier {
    let mode: MediaMode
    @Environment(\.navigate) private var navigate

    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    navigate(.extensions(ExtensionsTab(mode: mode)))
                } label: {
                    Label("Extensions", systemImage: "puzzlepiece.extension")
                }
                .accessibilityIdentifier("browse-extensions")
            }
        }
    }
}
