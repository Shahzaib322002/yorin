import SwiftUI

/// A soft moving highlight over a placeholder. Static with Reduce Motion.
struct TVShimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = -1

    func body(content: Content) -> some View {
        content
            .overlay {
                if !reduceMotion {
                    GeometryReader { proxy in
                        LinearGradient(
                            colors: [.clear, Color.white.opacity(0.07), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: proxy.size.width * 0.6)
                        .offset(x: phase * proxy.size.width * 1.6)
                    }
                    .clipped()
                    .allowsHitTesting(false)
                }
            }
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: 1.8).repeatForever(autoreverses: false)) { phase = 1 }
            }
    }
}

extension View {
    func tvShimmer() -> some View {
        modifier(TVShimmer())
    }
}

/// A row in its real shape while it loads: a title bar and cards that shimmer.
struct TVSkeletonRow: View {
    var style = TVRowStyle.poster
    var count = 6
    @Environment(\.tvInset) private var inset

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RoundedRectangle(cornerRadius: 8)
                .fill(TVTheme.surface)
                .frame(width: 320, height: 36)
                .padding(.leading, inset)
                .tvShimmer()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: TVTheme.cardGap) {
                    ForEach(0 ..< count, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: TVTheme.space2) {
                            RoundedRectangle(cornerRadius: TVTheme.cornerRadius)
                                .fill(TVTheme.surface)
                                .frame(width: style.cardWidth, height: style.cardHeight)
                                .tvShimmer()
                            // The two caption lines every card reserves.
                            VStack(alignment: .leading, spacing: 4) {
                                RoundedRectangle(cornerRadius: 6).fill(TVTheme.surface)
                                    .frame(width: style.cardWidth * 0.7, height: 24)
                                RoundedRectangle(cornerRadius: 6).fill(TVTheme.surface)
                                    .frame(width: style.cardWidth * 0.5, height: 20)
                            }
                            .frame(height: 64, alignment: .topLeading)
                            .tvShimmer()
                        }
                    }
                }
                .padding(.leading, inset)
                .padding(.vertical, TVTheme.space4)
            }
            // A scroll view takes the proposed width, so six cards cannot widen the page.
            .scrollDisabled(true)
        }
        .accessibilityHidden(true)
    }
}

/// The hero while it loads.
struct TVSkeletonHero: View {
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            TVTheme.surface.tvShimmer()
            VStack(alignment: .leading, spacing: TVTheme.space3) {
                RoundedRectangle(cornerRadius: 8).fill(TVTheme.raised).frame(width: 560, height: 64)
                RoundedRectangle(cornerRadius: 8).fill(TVTheme.raised).frame(width: 400, height: 28)
                RoundedRectangle(cornerRadius: 8).fill(TVTheme.raised).frame(width: 720, height: 84)
            }
            .padding(.leading, TVTheme.contentInset)
            .padding(.bottom, TVTheme.space6)
            .opacity(0.6)
        }
        .frame(height: TVTheme.heroHeight)
        .accessibilityHidden(true)
    }
}

/// An empty page: one line and one action.
struct TVEmptyState: View {
    let systemImage: String
    let title: String
    var detail: String?
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: TVTheme.space3) {
            Image(systemName: systemImage)
                .font(.system(size: 72, weight: .light))
                .foregroundStyle(TVTheme.secondary)
            Text(title)
                .font(TVTheme.Fonts.headline)
                .foregroundStyle(TVTheme.text)
                .multilineTextAlignment(.center)
            if let detail {
                Text(detail)
                    .font(TVTheme.Fonts.body)
                    .foregroundStyle(TVTheme.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 900)
            }
            Button(actionTitle, action: action)
                .font(TVTheme.Fonts.button)
                .tvFocusable("state.action")
                .padding(.top, TVTheme.space2)
        }
        .frame(maxWidth: .infinity)
        .padding(TVTheme.space6)
    }
}

/// What failed and Try again.
struct TVErrorState: View {
    let what: String
    var detail: String?
    let retry: () -> Void

    var body: some View {
        TVEmptyState(
            systemImage: "exclamationmark.triangle",
            title: what,
            detail: detail,
            actionTitle: "Try again",
            action: retry
        )
    }
}

/// An error that belongs to one row: the cards stay out, the line and the button take their place.
struct TVRowError: View {
    let title: String
    let what: String
    let retry: () -> Void
    @Environment(\.tvInset) private var inset

    var body: some View {
        VStack(alignment: .leading, spacing: TVTheme.space2) {
            TVSectionTitle(text: title)
            HStack(spacing: TVTheme.space3) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(TVTheme.secondary)
                Text(what)
                    .font(TVTheme.Fonts.body)
                    .foregroundStyle(TVTheme.secondary)
                Button("Try again", action: retry)
                    .font(TVTheme.Fonts.button)
            }
            .padding(.vertical, TVTheme.space2)
        }
        .padding(.leading, inset)
        .focusSection()
    }
}

/// "You're offline" above the content; the cached rows stay.
struct TVOfflineBanner: View {
    var body: some View {
        HStack(spacing: TVTheme.space2) {
            Image(systemName: "wifi.slash")
            Text("You're offline. Showing what was saved.")
        }
        .font(TVTheme.Fonts.captionMedium)
        .foregroundStyle(TVTheme.text)
        .padding(.horizontal, TVTheme.space3)
        .padding(.vertical, TVTheme.unit * 1.5)
        .background(TVTheme.raised, in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

/// A filter chip: a focusable capsule, filled with the accent when it is the selection, white while focused.
struct TVChip: View {
    let title: String
    var systemImage: String?
    let selected: Bool
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: TVTheme.unit) {
                if let systemImage {
                    Image(systemName: systemImage)
                }
                Text(title)
            }
        }
        .buttonStyle(TVChipStyle(selected: selected))
        .tvFocusable(id)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct TVChipStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        StyleContent(configuration: configuration, selected: selected)
    }

    private struct StyleContent: View {
        let configuration: ButtonStyleConfiguration
        let selected: Bool
        @Environment(\.isFocused) private var focused
        @Environment(\.tvAccent) private var accent

        var body: some View {
            configuration.label
                .font(TVTheme.Fonts.captionMedium)
                .padding(.horizontal, TVTheme.space3)
                .frame(height: TVTheme.unit * 7)
                .foregroundStyle(focused || selected ? Color.black : TVTheme.text)
                .background(fill, in: Capsule())
                .scaleEffect(focused ? 1.08 : 1)
                .shadow(color: .black.opacity(focused ? 0.45 : 0), radius: 18, y: 10)
                .animation(.easeOut(duration: 0.16), value: focused)
        }

        private var fill: Color {
            if focused {
                return Color.white.opacity(0.96)
            }
            return selected ? accent : TVTheme.raised
        }
    }
}

/// The main action (Play, Resume): the accent colour with dark text, white while focused.
struct TVPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StyleContent(configuration: configuration)
    }

    private struct StyleContent: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var focused
        @Environment(\.tvAccent) private var accent

        var body: some View {
            configuration.label
                .padding(.horizontal, TVTheme.space4)
                .frame(height: TVTheme.unit * 9)
                .foregroundStyle(Color.black)
                .background(focused ? Color.white : accent, in: Capsule())
                .scaleEffect(focused ? 1.06 : 1)
                .shadow(color: .black.opacity(focused ? 0.5 : 0), radius: 20, y: 12)
                .animation(.easeOut(duration: 0.16), value: focused)
        }
    }
}
