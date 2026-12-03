import SwiftUI

/// The showcase "What's new" for Anime, Movies & TV: six animated pages (the modes, the chip switching, the player's
/// gestures, skip intro, sources, and what comes next), with the feature switch on the first page.
struct MediaShowcaseView: View {
    let notes: ReleaseNotes

    enum Page: Int, CaseIterable, Identifiable {
        case hero, modes, player, skip, sources, next

        var id: Int {
            rawValue
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page: Page = .hero
    /// Drives every page's loop; stays 0 with Reduce Motion on.
    @State private var tick = 0
    private var modes = MediaModeStore.shared

    init(notes: ReleaseNotes) {
        self.notes = notes
        #if DEBUG
            // Screenshots: `-uitest-whatsnew-page 3` opens on the fourth page.
            let arguments = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "-uitest-whatsnew-page"), index + 1 < arguments.count,
               let start = Int(arguments[index + 1]).flatMap(Page.init(rawValue:)) {
                _page = State(initialValue: start)
            }
        #endif
    }

    var body: some View {
        ZStack {
            ShowcaseBackdrop(tint: tint, tick: tick)
                .ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                TabView(selection: $page) {
                    ForEach(Page.allCases) { page in
                        ScrollView {
                            content(page)
                                .frame(maxWidth: 520)
                                .padding(.horizontal, 22)
                                .padding(.vertical, 8)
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
        }
        .task(id: reduceMotion) {
            guard !reduceMotion else {
                tick = 0
                return
            }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.6))
                withAnimation(.smooth(duration: 0.6)) { tick += 1 }
            }
        }
        .onChange(of: page) { Haptics.play(.selection) }
    }

    private var tint: Color {
        switch page {
        case .hero: [Color.pink, .purple, .orange][tick % 3]
        case .modes: ShowcaseModes.mode(tick).tint
        case .player: .purple
        case .skip: .orange
        case .sources: .teal
        case .next: .indigo
        }
    }

    private var topBar: some View {
        HStack {
            Label("What's new", systemImage: "sparkles")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
            if page != .next {
                Button("Skip") { dismiss() }
                    .font(.subheadline.weight(.semibold))
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private func content(_ page: Page) -> some View {
        switch page {
        case .hero: ShowcaseHeroPage(tick: tick, title: notes.title)
        case .modes: ShowcaseModesPage(tick: tick)
        case .player: ShowcasePlayerPage(tick: tick)
        case .skip: ShowcaseSkipPage(tick: tick)
        case .sources: ShowcaseSourcesPage(tick: tick)
        case .next: ShowcaseNextPage(tick: tick)
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 14) {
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
            Button {
                advance()
            } label: {
                Text(buttonTitle)
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .contentTransition(.interpolate)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .frame(maxWidth: 520)
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 16)
    }

    private var buttonTitle: String {
        guard page == .next else { return "Continue" }
        return modes.featureEnabled ? "Start watching" : "Done"
    }

    private func advance() {
        if let next = Page(rawValue: page.rawValue + 1) {
            withAnimation(.smooth) { page = next }
            return
        }
        if modes.featureEnabled {
            MediaModeSwitch.select(.anime)
        }
        dismiss()
    }
}

/// Soft blurred colour blobs that drift and take the page's tint.
struct ShowcaseBackdrop: View {
    let tint: Color
    let tick: Int

    @Environment(\.palette) private var palette

    var body: some View {
        ZStack {
            palette.background
            Circle()
                .fill(tint.opacity(0.35))
                .frame(width: 340)
                .blur(radius: 90)
                .offset(x: tick.isMultiple(of: 2) ? -120 : -60, y: -260)
            Circle()
                .fill(tint.opacity(0.22))
                .frame(width: 280)
                .blur(radius: 80)
                .offset(x: tick.isMultiple(of: 2) ? 140 : 90, y: 40)
        }
        .animation(.smooth(duration: 1.4), value: tick)
        .animation(.smooth(duration: 0.8), value: tint)
    }
}

/// A page's headline and body.
struct ShowcaseHeading: View {
    let title: String
    let detail: String
    var systemImage: String?

    var body: some View {
        VStack(spacing: 8) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.tint)
            }
            Text(title)
                .font(.title.weight(.bold))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Page one: the three modes as a poster fan, the title, and the switch.
private struct ShowcaseHeroPage: View {
    let tick: Int
    let title: String

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 26) {
            ZStack {
                ForEach(0 ..< 3, id: \.self) { index in
                    let mode = [MediaMode.manga, .anime, .moviesTV][(index + tick) % 3]
                    ShowcasePoster(seed: "\(mode.rawValue)-hero", systemImage: mode.systemImage, label: mode.title)
                        .frame(width: 128)
                        .rotationEffect(.degrees(Double(index - 1) * 12))
                        .offset(x: CGFloat(index - 1) * 84, y: index == 1 ? -10 : 14)
                        .zIndex(index == 1 ? 1 : 0)
                        .shadow(color: .black.opacity(0.3), radius: 14, y: 8)
                }
            }
            .frame(height: 230)
            .padding(.top, 12)
            .accessibilityHidden(true)
            VStack(spacing: 10) {
                Text("New in \(Brand.name)")
                    .font(.footnote.weight(.bold))
                    .textCase(.uppercase)
                    .foregroundStyle(.tint)
                Text(title)
                    .font(.largeTitle.weight(.heavy))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text("Watch anime, shows and movies right next to your manga. Same app, same look, three modes.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                FeatureSwitchRow(feature: .media)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(
                        palette.card(dark: colorScheme == .dark),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                    )
                Text("Off means nothing changes. You can switch it in Settings any time.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 16)
            }
        }
    }
}

/// A poster-shaped gradient card with a mode glyph.
struct ShowcasePoster: View {
    let seed: String
    var systemImage = "play.fill"
    var label: String?

    var body: some View {
        MediaPlaceholder(seed: seed, systemImage: systemImage)
            .aspectRatio(2 / 3, contentMode: .fit)
            .overlay(alignment: .bottomLeading) {
                if let label {
                    Text(label)
                        .font(.caption.weight(.heavy))
                        .foregroundStyle(.white)
                        .padding(8)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.15)))
    }
}

enum ShowcaseModes {
    static func mode(_ tick: Int) -> MediaMode {
        MediaMode.allCases[tick % MediaMode.allCases.count]
    }
}
