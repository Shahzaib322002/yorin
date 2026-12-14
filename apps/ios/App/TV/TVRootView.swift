import SwiftUI

/// The shell: a side menu over the content that collapses to icons when focus moves into the content and expands
/// when it comes back, the section's page, title pages pushed on a navigation stack, the first-launch setup and the
/// purge notice.
struct TVRootView: View {
    @Environment(TVModel.self) var model
    @State var section = TVSection.home
    @State private var step: TVSetupStep?
    @State var path: [TVItem] = []
    @State private var presented: TVPresentedPlayback?
    @State private var playError: String?
    @State private var memories = Dictionary(uniqueKeysWithValues: TVSection.allCases.map { ($0, TVFocusMemory()) })
    @State var settled = false
    @FocusState var focus: TVFocusID?

    private var expanded: Bool {
        if case .rail = focus {
            return true
        }
        return false
    }

    var memory: TVFocusMemory {
        memories[section] ?? TVFocusMemory()
    }

    var body: some View {
        ZStack {
            TVTheme.background.ignoresSafeArea()
            if !model.ready {
                Color.clear
            } else if model.setupDone {
                stack
            } else {
                TVWelcomeView(step: $step) { model.setupDone = true }
            }
        }
        .tvSetupCovers($step)
        .fullScreenCover(item: $presented) { TVPlayerScreen(session: $0.session) }
        .alert("Yorin", isPresented: Binding(get: { playError != nil }, set: {
            if !$0 {
                playError = nil
            }
        })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(playError ?? "")
        }
        .environment(\.tvOpenSetup) { step = $0 }
        .environment(\.tvOpen) { path.append($0) }
        .environment(\.tvPlay) { item in Task { await play(item) } }
        .onAppear { applyDebugLaunch() }
        .task { await model.media.start() }
        .task { await model.manga.start() }
        #if DEBUG
            .task {
                guard TVSeed.enabled, CommandLine.arguments.contains("-tvPlayFixture"),
                      let session = TVFixtures.session() else { return }
                try? await Task.sleep(for: .seconds(4))
                presented = TVPresentedPlayback(session: session)
            }
        #endif
    }

    /// Play on a card: a library title resumes in the player; any other opens its page, which stores it.
    private func play(_ item: TVItem) async {
        guard case let .library(id) = item.origin else {
            path.append(item)
            return
        }
        do {
            let playable = try await TVPlayback.playable(mediaID: id, app: model)
            presented = try await TVPresentedPlayback(
                session: TVPlayback.session(playable, startID: item.resumeEpisodeID, app: model)
            )
        } catch {
            playError = TVPlayerModel.text(error)
        }
    }

    private var stack: some View {
        NavigationStack(path: $path) {
            shell
                .navigationDestination(for: TVItem.self) { TVDestination(item: $0) }
                .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var shell: some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                if model.showsPurgeNotice {
                    TVPurgeNotice { step = .receive }
                }
                section.content
                    .id(section)
                    .environment(\.tvAccent, section.accent)
                    .environment(\.tvRestore) { memory.item(in: $0) }
                    .environment(\.tvMemory, memory)
                    .overlay {
                        // The menu dims what is behind it while it is open.
                        Color.black.opacity(expanded ? 0.45 : 0)
                            .allowsHitTesting(false)
                            .animation(TVTheme.railSpring, value: expanded)
                    }
                    .focusSection()
                    .onExitCommand { focus = .rail(section) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            rail
        }
        .ignoresSafeArea()
        .environment(\.tvFocus, $focus)
        .defaultFocus($focus, .item(memory.lastItem ?? "hero.play"))
        .onChange(of: memory.firstItem) { _, first in
            guard let first, !settled || first == "hero.play" else { return }
            focus = .item(first)
        }
        .onChange(of: focus) { old, new in
            switch new {
            case let .rail(target):
                // Arrival: the page's first focusable thing takes focus once it exists (see `firstItem`).
                guard old != nil || settled else { break }
                if section != target {
                    section = target
                }
            case let .item(id):
                if let row = id.split(separator: "/").first, id.contains("/") {
                    memory.report(row: String(row), item: id)
                } else if !id.hasPrefix("hero.") {
                    memory.lastItem = id
                }
                settled = true
                restoreAfterRail(from: old, to: id)
            case nil:
                break
            }
        }
    }

    /// Right from the rail enters the content where the user was last, not where the geometry points.
    private func restoreAfterRail(from old: TVFocusID?, to id: String) {
        guard case .rail = old, let last = memory.lastItem, last != id, last.contains("/") else { return }
        focus = .item(last)
    }

    // MARK: Rail

    private var rail: some View {
        ZStack(alignment: .leading) {
            // A soft fade keeps the icons legible over a backdrop while collapsed.
            LinearGradient(
                colors: [TVTheme.background.opacity(0.6), .clear],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: 320)
            .opacity(expanded ? 0 : 1)
            .allowsHitTesting(false)
            panel
                .padding(.leading, TVTheme.railLeading)
                .padding(.vertical, TVTheme.safeVertical)
        }
        .animation(TVTheme.railSpring, value: expanded)
    }

    /// The panel: from 40 pt, the pills 16 pt inside it, the icons (24 pt inside a pill) on the 80 pt margin.
    private var panel: some View {
        VStack(alignment: .leading, spacing: TVTheme.space2) {
            brand
            Spacer(minLength: 0)
            ForEach(TVSection.allCases) { item in
                Button { section = item } label: {
                    railLabel(item)
                }
                .buttonStyle(TVRailStyle(current: section == item, accent: item.accent, expanded: expanded))
                .focusEffectDisabled()
                .focused($focus, equals: .rail(item))
                .accessibilityLabel(item.title)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, TVTheme.railPanelPadding)
        .frame(width: expanded ? TVTheme.railExpanded : TVTheme.railCollapsed, alignment: .leading)
        .frame(maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 44, style: .continuous)
                .fill(TVTheme.surface)
                .shadow(color: .black.opacity(0.5), radius: 40, x: 10)
                .opacity(expanded ? 1 : 0)
                .animation(TVTheme.railSpring, value: expanded)
        }
        .focusSection()
    }

    private var brand: some View {
        HStack(spacing: TVTheme.space2) {
            Text("夜")
                .font(TVTheme.Fonts.brand)
                .foregroundStyle(TVTheme.accent)
                .frame(width: TVTheme.railIcon)
            if expanded {
                Text("Yorin")
                    .font(TVTheme.Fonts.brand)
                    .foregroundStyle(TVTheme.text)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, TVTheme.railPillPadding)
        .frame(height: TVTheme.railRow, alignment: .leading)
    }

    private func railLabel(_ item: TVSection) -> some View {
        HStack(spacing: TVTheme.space2) {
            Image(systemName: item.systemImage)
                .font(.system(size: 32, weight: .semibold))
                .frame(width: TVTheme.railIcon)
            if expanded {
                Text(item.title)
                    .font(TVTheme.Fonts.bodyMedium)
                    .lineLimit(1)
                    .transition(.opacity)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, TVTheme.railPillPadding)
        .frame(height: TVTheme.railRow)
    }
}

/// A side-menu row: icon only, or icon and name when the menu is open. The focused row is a white pill, the current
/// section keeps its accent colour.
struct TVRailStyle: ButtonStyle {
    let current: Bool
    let accent: Color
    let expanded: Bool

    func makeBody(configuration: Configuration) -> some View {
        StyleContent(configuration: configuration, current: current, accent: accent, expanded: expanded)
    }

    private struct StyleContent: View {
        let configuration: ButtonStyleConfiguration
        let current: Bool
        let accent: Color
        let expanded: Bool
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .foregroundStyle(foreground)
                .background {
                    Capsule().fill(Color.white.opacity(focused ? 0.95 : 0))
                }
                .shadow(color: .black.opacity(focused ? 0.35 : 0), radius: 14, y: 8)
                .animation(.easeOut(duration: 0.16), value: focused)
        }

        private var foreground: Color {
            if focused {
                return .black
            }
            return current ? accent : TVTheme.text.opacity(expanded ? 0.9 : 0.75)
        }
    }
}

extension EnvironmentValues {
    @Entry var tvOpenSetup: (TVSetupStep) -> Void = { _ in }
}

/// "Apple TV cleared Yorin's storage": a library existed, the account isn't signed in, and now it is empty.
struct TVPurgeNotice: View {
    @Environment(TVModel.self) var model
    let receive: () -> Void

    var body: some View {
        HStack(spacing: TVTheme.space3) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(TVTheme.accent)
            Text("Apple TV cleared Yorin's storage")
                .font(TVTheme.Fonts.bodyMedium)
                .foregroundStyle(TVTheme.text)
            Spacer()
            Button("Receive from iPhone", action: receive)
            Button("Dismiss") { model.dismissPurgeNotice() }
        }
        .padding(.top, TVTheme.safeVertical)
        .padding(.leading, TVTheme.contentInset)
        .padding(.trailing, TVTheme.safeSide)
    }
}

/// Where an item goes when opened: a manga page of the Browse flow, or a title page.
struct TVDestination: View {
    let item: TVItem

    var body: some View {
        switch item.origin {
        case let .manga(id): TVMangaTitleView(mangaID: id)
        case .mangaSources: TVMangaBrowseView()
        case let .mangaSource(id): TVMangaSourceView(sourceID: id)
        case let .mangaRepo(address): TVMangaRepoView(address: address)
        default: TVTitleView(item: item)
        }
    }
}
