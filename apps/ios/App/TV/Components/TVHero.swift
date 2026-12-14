import SwiftUI

/// The full-bleed hero: backdrop, a scrim from the left, the title (logo or text), one line of facts, three lines
/// of overview and the buttons. Play takes the first focus. It moves to the next title every 8 seconds, only while
/// nothing in it has focus and Reduce Motion is off, with a crossfade.
struct TVHero: View {
    let items: [TVItem]
    var firstFocusID: String? = "hero.play"

    @State private var index = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.tvFocus) private var focus
    @Environment(\.tvOpen) private var open
    @Environment(\.tvPlay) private var play
    @Environment(\.tvAccent) private var accent

    static let advance: Duration = .seconds(8)

    private var current: TVItem? {
        items.isEmpty ? nil : items[min(index, items.count - 1)]
    }

    private var hasFocus: Bool {
        guard let value = focus?.wrappedValue, case let .item(id) = value else { return false }
        return id.hasPrefix("hero.")
    }

    private var advances: Bool {
        !reduceMotion && !hasFocus && items.count > 1
    }

    var body: some View {
        if let current {
            ZStack(alignment: .bottomLeading) {
                TVBackdrop(url: current.backdrop ?? current.poster)
                    .id(current.id)
                    .transition(.opacity)
                TVScrims()
                details(current)
                    .id(current.id)
                    .transition(.opacity)
                if items.count > 1 {
                    TVPageDots(count: items.count, index: index)
                        .padding(.trailing, TVTheme.safeSide)
                        .padding(.bottom, TVTheme.space6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
            }
            .frame(height: TVTheme.heroHeight)
            .clipped()
            .task(id: advances) {
                guard advances else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: Self.advance)
                    guard !Task.isCancelled else { return }
                    withAnimation(TVTheme.fade) { index = (index + 1) % items.count }
                }
            }
            .onChange(of: items.count) { _, count in
                if index >= count {
                    index = 0
                }
            }
        }
    }

    private func details(_ item: TVItem) -> some View {
        VStack(alignment: .leading, spacing: TVTheme.space2) {
            if let eyebrow = item.eyebrow {
                Text(eyebrow.uppercased())
                    .font(TVTheme.Fonts.captionMedium)
                    .tracking(1.5)
                    .foregroundStyle(accent)
            }
            TVTitleLockup(title: item.title, logo: item.logo)
            if !item.facts.isEmpty {
                Text(item.factsLine)
                    .font(TVTheme.Fonts.bodyMedium)
                    .foregroundStyle(TVTheme.secondary)
                    .lineLimit(1)
            }
            if let overview = item.overview, !overview.isEmpty {
                Text(overview)
                    .font(TVTheme.Fonts.body)
                    .foregroundStyle(TVTheme.text.opacity(0.88))
                    .lineLimit(3)
                    .frame(maxWidth: 860, alignment: .leading)
            }
            HStack(spacing: TVTheme.space3) {
                Button { play(item) } label: {
                    Label("Play", systemImage: "play.fill").font(TVTheme.Fonts.button)
                }
                .buttonStyle(TVPrimaryButtonStyle())
                .tvFocusable("hero.play")
                Button { open(item) } label: {
                    Label("More info", systemImage: "info.circle").font(TVTheme.Fonts.button)
                }
                .buttonStyle(.bordered)
                .tvFocusable("hero.info")
            }
            .padding(.top, TVTheme.space2)
        }
        .frame(maxWidth: 960, alignment: .leading)
        .padding(.leading, TVTheme.contentInset)
        .padding(.bottom, TVTheme.space6)
        .focusSection()
    }
}

/// The title as a lockup: the logo picture when there is one, else the name in the title style.
struct TVTitleLockup: View {
    let title: String
    var logo: String?
    var maxHeight: CGFloat = 150

    var body: some View {
        if let logo, !logo.isEmpty {
            TVRemoteImage(url: logo, width: 560, height: maxHeight, fit: true, placeholder: .clear)
                .frame(maxWidth: 560, alignment: .leading)
                .accessibilityLabel(title)
        } else {
            Text(title)
                .font(TVTheme.Fonts.title)
                .foregroundStyle(TVTheme.text)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .shadow(color: .black.opacity(0.5), radius: 12, y: 4)
        }
    }
}

/// Left-to-right and bottom scrims that make the text readable on any picture.
struct TVScrims: View {
    var body: some View {
        ZStack {
            LinearGradient(
                stops: [
                    .init(color: TVTheme.scrim.opacity(0.96), location: 0),
                    .init(color: TVTheme.scrim.opacity(0.80), location: 0.38),
                    .init(color: TVTheme.scrim.opacity(0.15), location: 0.72),
                    .init(color: .clear, location: 1),
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.55),
                    .init(color: TVTheme.scrim.opacity(0.85), location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .allowsHitTesting(false)
    }
}

struct TVPageDots: View {
    let count: Int
    let index: Int
    @Environment(\.tvAccent) private var accent

    var body: some View {
        HStack(spacing: TVTheme.unit) {
            ForEach(0 ..< min(count, 8), id: \.self) { dot in
                Capsule()
                    .fill(dot == index ? accent : Color.white.opacity(0.35))
                    .frame(width: dot == index ? 28 : 10, height: 10)
            }
        }
        .animation(TVTheme.fade, value: index)
        .accessibilityHidden(true)
    }
}

/// First run: no library yet, so the hero offers to bring one.
struct TVGetLibraryHero: View {
    @Environment(\.tvOpenSetup) private var openSetup

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: [TVTheme.raised, TVTheme.surface],
                startPoint: .topTrailing,
                endPoint: .bottomLeading
            )
            Image(systemName: "play.square.stack")
                .font(.system(size: 360, weight: .ultraLight))
                .foregroundStyle(Color.white.opacity(0.05))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                .padding(.trailing, TVTheme.safeSide)
            VStack(alignment: .leading, spacing: TVTheme.space2) {
                Text("Get your library")
                    .font(TVTheme.Fonts.title)
                    .foregroundStyle(TVTheme.text)
                Text("Watch what you saved on your iPhone, with your progress.")
                    .font(TVTheme.Fonts.body)
                    .foregroundStyle(TVTheme.secondary)
                HStack(spacing: TVTheme.space3) {
                    Button { openSetup(.signIn) } label: {
                        Label("Sign in with your phone", systemImage: "qrcode").font(TVTheme.Fonts.button)
                    }
                    .buttonStyle(TVPrimaryButtonStyle())
                    .tvFocusable("hero.play")
                    Button { openSetup(.receive) } label: {
                        Label("Receive from iPhone", systemImage: "iphone.and.arrow.forward")
                            .font(TVTheme.Fonts.button)
                    }
                    .buttonStyle(.bordered)
                    .tvFocusable("hero.info")
                }
                .padding(.top, TVTheme.space2)
            }
            .padding(.leading, TVTheme.contentInset)
            .padding(.bottom, TVTheme.space6)
            .focusSection()
        }
        .frame(height: TVTheme.heroHeight)
    }
}
