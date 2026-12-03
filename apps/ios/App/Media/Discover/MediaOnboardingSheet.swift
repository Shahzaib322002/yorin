import SwiftUI

/// The first visit to Anime or Movies & TV: four pages in the What's new showcase style (gradient stage, title,
/// body, dots, Skip / Next). Page buttons close the sheet and go where they say.
struct MediaOnboardingSheet: View {
    let mode: MediaMode
    let finish: (Action) -> Void

    enum Action {
        case skip, getSources, trackLibrary, startWatching
    }

    enum Page: Int, CaseIterable, Identifiable {
        case modes, sources, lists, ready

        var id: Int {
            rawValue
        }
    }

    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page: Page = .modes
    @State private var tick = 0

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                ForEach(Page.allCases) { page in
                    ScrollView {
                        content(page)
                            .frame(maxWidth: 520)
                            .padding(.horizontal, 22)
                            .padding(.top, 22)
                            .frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .tag(page)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .animation(.smooth, value: page)
            bottomBar
        }
        .themedBackground()
        .presentationDragIndicator(.visible)
        .task(id: reduceMotion) {
            guard !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.6))
                withAnimation(.smooth(duration: 0.6)) { tick += 1 }
            }
        }
        .onChange(of: page) { Haptics.play(.selection) }
        .accessibilityIdentifier("media.onboarding")
    }

    private func content(_ page: Page) -> some View {
        VStack(spacing: 24) {
            stage(page)
                .frame(height: 280)
                .accessibilityHidden(true)
            ShowcaseHeading(title: title(page), detail: detail(page))
            if let action = action(page) {
                Button(action.title) { finish(action.action) }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
            }
        }
    }

    private func stage(_ page: Page) -> some View {
        let colors: [Color] = switch page {
        case .modes: [Color(red: 0.07, green: 0.09, blue: 0.16), .purple]
        case .sources: [Color(red: 0.05, green: 0.12, blue: 0.16), .teal]
        case .lists: [Color(red: 0.06, green: 0.08, blue: 0.18), .blue]
        case .ready: [Color(red: 0.14, green: 0.06, blue: 0.12), .pink]
        }
        return RoundedRectangle(cornerRadius: 28, style: .continuous)
            .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay { stageContent(page) }
    }

    @ViewBuilder
    private func stageContent(_ page: Page) -> some View {
        switch page {
        case .modes:
            modesStage
        case .sources:
            sourcesStage
        case .lists:
            listsStage
        case .ready:
            readyStage
        }
    }

    private var modesStage: some View {
        let shown = ShowcaseModes.mode(tick)
        return HStack(spacing: 8) {
            Image(systemName: shown.systemImage).contentTransition(.symbolEffect(.replace))
            Text(shown.title).contentTransition(.interpolate)
            Image(systemName: "chevron.down").font(.caption.weight(.bold))
        }
        .font(.title3.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
        .background(Capsule().fill(.white.opacity(0.14)))
        .overlay(Capsule().strokeBorder(.white.opacity(0.3)))
    }

    private var sourcesStage: some View {
        HStack(spacing: 14) {
            ForEach(0 ..< 3, id: \.self) { index in
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.white.opacity(index == tick % 3 ? 0.3 : 0.14))
                    .frame(width: 64, height: 64)
                    .overlay {
                        Image(systemName: mode == .moviesTV ? "puzzlepiece.extension.fill" : "play.tv.fill")
                            .font(.title2)
                            .foregroundStyle(.white)
                    }
                    .scaleEffect(index == tick % 3 ? 1.1 : 1)
            }
        }
    }

    private var listsStage: some View {
        VStack(spacing: 12) {
            ForEach(["AniList", "MyAnimeList"], id: \.self) { name in
                HStack {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(name).fontWeight(.semibold)
                    Spacer()
                    Text(tick.isMultiple(of: 2) ? "Synced" : "Importing…").font(.footnote).opacity(0.8)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.14)))
            }
        }
        .padding(.horizontal, 36)
    }

    private var readyStage: some View {
        HStack(spacing: -24) {
            ForEach(0 ..< 3, id: \.self) { index in
                ShowcasePoster(seed: "ready-\(index + tick % 3)")
                    .frame(width: 92)
                    .rotationEffect(.degrees(Double(index - 1) * 8))
                    .zIndex(index == 1 ? 1 : 0)
                    .shadow(color: .black.opacity(0.3), radius: 10, y: 6)
            }
        }
    }

    private func title(_ page: Page) -> String {
        switch page {
        case .modes: "Switch modes anytime"
        case .sources: "Add your sources"
        case .lists: "Bring your lists"
        case .ready: "You're ready"
        }
    }

    private func detail(_ page: Page) -> String {
        switch page {
        case .modes:
            "The chip at the top of Library, Recents, Browse and Search switches between Manga, Anime and Movies & TV. "
                + "Each mode keeps its own place."
        case .sources:
            mode == .moviesTV
                ? "Movies and shows come from Stremio add-ons you add by URL. Cinemeta and OpenSubtitles come built in."
                : "Anime comes from sources you install in Extensions & Add-ons. Install one or two to start watching."
        case .lists:
            "Already on AniList or MyAnimeList? Track your library imports your anime list and keeps it in sync as "
                + "you watch."
        case .ready:
            "Browse › Discover has what's trending, this season and what airs today, plus picks based on what you "
                + "finish."
        }
    }

    private func action(_ page: Page) -> (title: String, action: Action)? {
        switch page {
        case .sources: ("Get sources", .getSources)
        case .lists: ("Track your library", .trackLibrary)
        default: nil
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 16) {
            HStack(spacing: 7) {
                ForEach(Page.allCases) { dot in
                    Capsule()
                        .fill(dot == page ? palette.primary : Color.primary.opacity(0.18))
                        .frame(width: dot == page ? 22 : 7, height: 7)
                        .animation(.snappy, value: page)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Page \(page.rawValue + 1) of \(Page.allCases.count)")
            HStack {
                if page != .ready {
                    Button("Skip") { finish(.skip) }
                        .font(.body.weight(.semibold))
                }
                Spacer()
                Button {
                    if let next = Page(rawValue: page.rawValue + 1) {
                        withAnimation(.smooth) { page = next }
                    } else {
                        finish(.startWatching)
                    }
                } label: {
                    Text(page == .ready ? "Start watching" : "Next")
                        .font(.headline)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .accessibilityIdentifier("media.onboarding.next")
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 16)
    }
}
