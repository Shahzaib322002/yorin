import SwiftUI

/// The Browse tab's first page in every mode. Traditional opens on the mode's sources (Browse › Sources); in
/// Anime, Movies & TV and Books it has Discover next to them. Modern opens on Discover, with Sources next to it.
/// The style is picked in the Browse options menu or Settings › Browse.
struct BrowseScreen: View {
    let mode: MediaMode

    @Environment(\.palette) private var palette
    @Environment(AppModel.self) private var app
    @Environment(\.navigate) private var navigate
    @State private var customizing = false
    @State private var debugCustomize = false
    @AppStorage(BrowseSourcesKeys.traditionalSegment) private var traditionalSegment = 1
    @AppStorage(BrowseSourcesKeys.modernSegment) private var modernSegment = 0
    private var store = BrowseStyleStore.shared

    init(mode: MediaMode) {
        self.mode = mode
    }

    var body: some View {
        Group {
            switch store.style {
            case .traditional:
                traditional
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) { optionsMenu }
                    }
                    .sheet(isPresented: $customizing) {
                        CustomizeBrowseSheet(mode: mode)
                    }
                    .modernBrowseHint()
            case .modern:
                modernWithSources
            }
        }
        .navigationTitle("Browse")
        .onAppear { store.recordVisit() }
        #if DEBUG
            .sheet(isPresented: $debugCustomize) { CustomizeBrowseSheet(mode: mode, startsLarge: true) }
            .task {
                guard BrowseDebugSeed.opensCustomize else { return }
                try? await Task.sleep(for: .seconds(2))
                debugCustomize = true
            }
        #endif
    }

    private var optionsMenu: some View {
        BrowseOptionsMenu(mode: mode, customize: { customizing = true }, extra: { extras })
    }

    /// Manage sources, Migration (manga) and Source health sit in the options menu in every mode.
    @ViewBuilder
    private var extras: some View {
        NavigationLink(value: Route.manageSources(mode)) {
            Label("Manage sources", systemImage: "slider.horizontal.3")
        }
        if mode == .manga {
            NavigationLink {
                MigrationSourcesView()
            } label: {
                Label("Migration", systemImage: "arrow.left.arrow.right")
            }
        }
        NavigationLink(value: Route.sourceHealth) {
            Label(
                app.health.problemCount > 0 ? "Source health (\(app.health.problemCount))" : "Source health",
                systemImage: "stethoscope"
            )
        }
    }

    // MARK: Traditional

    /// Manga: the sources. The other modes: Discover | Sources, opening on Sources.
    @ViewBuilder
    private var traditional: some View {
        if mode == .manga {
            BrowseSourcesView(mode: mode)
        } else {
            VStack(spacing: 0) {
                segmentPicker($traditionalSegment)
                if traditionalSegment == 0 {
                    traditionalDiscover
                } else {
                    BrowseSourcesView(mode: mode)
                }
            }
            .themedBackground()
            .task { await app.media.start() }
        }
    }

    @ViewBuilder
    private var traditionalDiscover: some View {
        switch mode {
        case .anime:
            DiscoverView().catalogOpener()
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { navigate(.schedule) } label: { Image(systemName: "calendar") }
                            .accessibilityLabel("Schedule")
                            .accessibilityIdentifier("discover.schedule")
                    }
                }
        case .moviesTV:
            TVDiscoverView()
        default:
            NovelBrowseView()
        }
    }

    // MARK: Modern

    /// Modern Browse with a Discover | Sources control on top (Discover first).
    private var modernWithSources: some View {
        VStack(spacing: 0) {
            segmentPicker($modernSegment)
            if modernSegment == 0 {
                modern
            } else {
                BrowseSourcesView(mode: mode)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) { optionsMenu }
                    }
                    .sheet(isPresented: $customizing) {
                        CustomizeBrowseSheet(mode: mode)
                    }
            }
        }
        .themedBackground()
    }

    private func segmentPicker(_ selection: Binding<Int>) -> some View {
        Picker("Browse", selection: selection) {
            Text("Discover").tag(0)
            Text("Sources").tag(1)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .accessibilityIdentifier("browse.segment")
    }

    /// Media modes wear their accent: anime pink, Movies & TV purple.
    @ViewBuilder
    private var modern: some View {
        switch mode {
        case .manga:
            ModernMangaBrowseView()
        case .anime:
            ModernAnimeBrowseView()
                .catalogOpener()
                .browseAccent(mode, base: palette)
        case .moviesTV:
            ModernTVBrowseView()
                .browseAccent(mode, base: palette)
        case .novels:
            NovelBrowseView()
        }
    }
}

extension View {
    /// Modern Browse in a media mode wears the mode's accent (anime pink, Movies & TV purple); manga keeps the theme.
    @ViewBuilder
    func browseAccent(_ mode: MediaMode, base: Palette) -> some View {
        switch mode {
        case .manga: self
        case .anime: showKind(.anime, base: base)
        case .moviesTV: showKind(.tv, base: base)
        case .novels: self
        }
    }
}

/// The Browse options in the toolbar: the style, Customize, and what the page adds (Migration, Source health,
/// Schedule).
struct BrowseOptionsMenu<Extra: View>: View {
    let mode: MediaMode
    let customize: () -> Void
    @ViewBuilder var extra: () -> Extra

    private var store = BrowseStyleStore.shared

    init(mode: MediaMode, customize: @escaping () -> Void, @ViewBuilder extra: @escaping () -> Extra) {
        self.mode = mode
        self.customize = customize
        self.extra = extra
    }

    var body: some View {
        @Bindable var store = store
        Menu {
            Section {
                Picker("Browse style", selection: Binding {
                    store.style
                } set: { style in
                    Haptics.play(.selection)
                    withAnimation(.snappy) { store.style = style }
                }) {
                    ForEach(BrowseStyle.allCases) { style in
                        Label(
                            style.title,
                            systemImage: style == .modern ? "square.grid.3x1.below.line.grid.1x2" : "list.bullet"
                        )
                        .tag(style)
                    }
                }
                .pickerStyle(.inline)
            } header: {
                Text("Browse style")
            }
            Button("Customize Browse…", systemImage: "slider.horizontal.3", action: customize)
            extra()
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("Browse options")
        .accessibilityIdentifier("browse.options")
    }
}

extension View {
    /// The one-time "Try Modern" card over the tab bar on Traditional Browse.
    func modernBrowseHint() -> some View {
        modifier(ModernBrowseHint())
    }
}

private struct ModernBrowseHint: ViewModifier {
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    private var store = BrowseStyleStore.shared

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            if store.showsHint {
                card
                    .onAppear { store.hintShown() }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    private var card: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles.rectangle.stack.fill")
                .font(.title2)
                .foregroundStyle(palette.primary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Try the new Browse")
                    .font(.subheadline.weight(.semibold))
                Text("Shelves of covers, a featured carousel, and a layout you arrange.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button("Try") {
                Haptics.play(.selection)
                withAnimation(.snappy) { store.style = .modern }
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .accessibilityIdentifier("browse.hint.try")
            Button {
                withAnimation(.snappy) { store.hintDismissed = true }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Not now")
        }
        .padding(14)
        .glassBackground(
            .regularMaterial,
            solid: palette.card(dark: colorScheme == .dark),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
        .accessibilityElement(children: .contain)
    }
}

extension BrowseStyleStore {
    /// Debug builds: `-uitest-browse-style modern|traditional` picks the style, `-uitest-browse-hint` shows the hint
    /// again, `-uitest-browse-cards wide|cover|cover_title` and `-uitest-browse-size compact|regular|large` set every
    /// mode's look.
    static func applyDebugArguments() {
        #if DEBUG
            enum Once {
                @MainActor static var applied = false
            }
            guard !Once.applied else { return }
            Once.applied = true
            let arguments = ProcessInfo.processInfo.arguments
            func value(_ flag: String) -> String? {
                guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
                return arguments[index + 1]
            }
            let store = shared
            if let style = value("-uitest-browse-style").flatMap(BrowseStyle.init(rawValue:)) {
                store.style = style
                store.hintDismissed = !arguments.contains("-uitest-browse-hint")
            }
            if arguments.contains("-uitest-browse-hint") {
                store.forceHintForDebug()
            }
            for mode in MediaMode.allCases {
                if let cards = value("-uitest-browse-cards").flatMap(BrowseCardStyle.init(rawValue:)) {
                    store.update(mode) { $0.cardStyle = cards }
                }
                if let size = value("-uitest-browse-size").flatMap(BrowseCoverSize.init(rawValue:)) {
                    store.update(mode) { $0.coverSize = size }
                }
            }
        #endif
    }
}

/// Settings › Browse: the style, and Customize Browse.
struct BrowseStyleSettingsSection: View {
    private var store = BrowseStyleStore.shared

    var body: some View {
        Section {
            BrowseStylePicker()
                .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
            NavigationLink {
                CustomizeBrowsePage()
            } label: {
                Label("Customize Browse", systemImage: "slider.horizontal.3")
            }
        } header: {
            Text("Browse style")
        } footer: {
            Text("Traditional opens on your sources. Modern opens on Discover, with Sources next to it.")
        }
        .themedRows()
    }
}

/// Debug builds: `-uitest-browse-scroll <section id>` scrolls Modern Browse to a section, for screenshots.
@MainActor
enum BrowseDebugScroll {
    static func run(_ proxy: ScrollViewProxy) async {
        #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: "-uitest-browse-scroll"),
                  index + 1 < arguments.count else { return }
            let target = arguments[index + 1]
            for _ in 0 ..< 3 {
                try? await Task.sleep(for: .seconds(3))
                proxy.scrollTo(target, anchor: .top)
            }
        #endif
    }
}
